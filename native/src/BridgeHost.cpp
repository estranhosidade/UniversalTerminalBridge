#include <windows.h>
#include <objbase.h>
#include <shellapi.h>
#include <strsafe.h>
#include <atomic>
#include <mutex>
#include <new>
#include <string>
#include <vector>
#include <sstream>
#include <iomanip>

#include "TerminalHandoff.h"

namespace {
constexpr wchar_t kBridgeClsid[] = L"{DC2577AE-DA61-4AA1-8327-88AEF2BB1D21}";
constexpr wchar_t kTargetRegistryPath[] = L"Software\\UniversalTerminalBridge";
constexpr wchar_t kTargetRegistryValue[] = L"TargetCLSID";
constexpr wchar_t kLogDirectory[] = L"\\UniversalTerminalBridge";

std::mutex g_logMutex;
std::atomic<long> g_serverLocks{0};

void Log(const std::wstring& message)
{
    std::lock_guard<std::mutex> lock(g_logMutex);
    wchar_t localAppData[MAX_PATH]{};
    DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", localAppData, ARRAYSIZE(localAppData));
    if (length == 0 || length >= ARRAYSIZE(localAppData)) {
        OutputDebugStringW((L"[UniversalTerminalBridge] " + message + L"\n").c_str());
        return;
    }

    std::wstring directory = std::wstring(localAppData) + kLogDirectory;
    CreateDirectoryW(directory.c_str(), nullptr);
    std::wstring file = directory + L"\\bridge.log";

    SYSTEMTIME now{};
    GetLocalTime(&now);
    wchar_t line[2048]{};
    StringCchPrintfW(line, ARRAYSIZE(line),
        L"%04u-%02u-%02u %02u:%02u:%02u.%03u  %s\r\n",
        now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute,
        now.wSecond, now.wMilliseconds, message.c_str());

    HANDLE handle = CreateFileW(file.c_str(), FILE_APPEND_DATA,
        FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS,
        FILE_ATTRIBUTE_NORMAL, nullptr);
    if (handle != INVALID_HANDLE_VALUE) {
        DWORD written = 0;
        WriteFile(handle, line, static_cast<DWORD>(wcslen(line) * sizeof(wchar_t)), &written, nullptr);
        CloseHandle(handle);
    }
}

HRESULT ReadTargetClsid(CLSID& clsid)
{
    HKEY key = nullptr;
    LONG result = RegOpenKeyExW(HKEY_CURRENT_USER, kTargetRegistryPath, 0, KEY_QUERY_VALUE, &key);
    if (result != ERROR_SUCCESS) {
        Log(L"No target configured. Run .\\utb.ps1 set-target <adapter-id> first.");
        return HRESULT_FROM_WIN32(result);
    }

    wchar_t value[128]{};
    DWORD type = 0;
    DWORD bytes = sizeof(value);
    result = RegQueryValueExW(key, kTargetRegistryValue, nullptr, &type,
        reinterpret_cast<BYTE*>(value), &bytes);
    RegCloseKey(key);

    if (result != ERROR_SUCCESS || type != REG_SZ || value[0] == L'\0') {
        Log(L"TargetCLSID is missing or malformed in HKCU\\Software\\UniversalTerminalBridge.");
        return result == ERROR_SUCCESS ? E_INVALIDARG : HRESULT_FROM_WIN32(result);
    }

    HRESULT hr = CLSIDFromString(value, &clsid);
    if (FAILED(hr)) {
        Log(L"TargetCLSID is not a valid GUID.");
        return hr;
    }

    CLSID bridge{};
    CLSIDFromString(kBridgeClsid, &bridge);
    if (IsEqualCLSID(clsid, bridge)) {
        Log(L"Refusing recursive routing: target CLSID points back to this bridge.");
        return E_INVALIDARG;
    }
    return S_OK;
}

HRESULT ProbeTarget(const wchar_t* value)
{
    if (!value || !*value) return E_INVALIDARG;
    CLSID clsid{};
    HRESULT hr = CLSIDFromString(value, &clsid);
    if (FAILED(hr)) return hr;

    CLSID bridge{};
    CLSIDFromString(kBridgeClsid, &bridge);
    if (IsEqualCLSID(clsid, bridge)) return E_INVALIDARG;

    ITerminalHandoff3* terminal = nullptr;
    hr = CoCreateInstance(clsid, nullptr, CLSCTX_LOCAL_SERVER,
        __uuidof(ITerminalHandoff3), reinterpret_cast<void**>(&terminal));
    if (SUCCEEDED(hr) && terminal) terminal->Release();
    return hr;
}

class BridgeObject final : public ITerminalHandoff3, public IDefaultTerminalMarker
{
public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** object) override
    {
        if (!object) return E_POINTER;
        *object = nullptr;

        Log(L"BridgeObject::QueryInterface requested IID " + GuidText(iid));

        if (IsEqualIID(iid, IID_IUnknown) || IsEqualIID(iid, __uuidof(ITerminalHandoff3))) {
            *object = static_cast<ITerminalHandoff3*>(this);
        } else if (IsEqualIID(iid, __uuidof(IDefaultTerminalMarker))) {
            *object = static_cast<IDefaultTerminalMarker*>(this);
        } else {
            Log(L"BridgeObject::QueryInterface returned E_NOINTERFACE for " + GuidText(iid));
            return E_NOINTERFACE;
        }

        AddRef();
        Log(L"BridgeObject::QueryInterface returned S_OK for " + GuidText(iid));
        return S_OK;
    }

    ULONG STDMETHODCALLTYPE AddRef() override
    {
        return ++references_;
    }

    ULONG STDMETHODCALLTYPE Release() override
    {
        ULONG remaining = --references_;
        if (remaining == 0) delete this;
        return remaining;
    }

    HRESULT STDMETHODCALLTYPE EstablishPtyHandoff(
        HANDLE* inPipe,
        HANDLE* outPipe,
        HANDLE signal,
        HANDLE reference,
        HANDLE server,
        HANDLE client,
        const TERMINAL_STARTUP_INFO* startupInfo) override
    {
        Log(L"EstablishPtyHandoff entered.");

        if (!inPipe || !outPipe) {
            Log(L"EstablishPtyHandoff rejected null output pointer.");
            return E_POINTER;
        }
        *inPipe = nullptr;
        *outPipe = nullptr;

        CLSID targetClsid{};
        HRESULT hr = ReadTargetClsid(targetClsid);
        if (FAILED(hr)) return hr;

        ITerminalHandoff3* target = nullptr;
        hr = CoCreateInstance(targetClsid, nullptr, CLSCTX_LOCAL_SERVER,
            __uuidof(ITerminalHandoff3), reinterpret_cast<void**>(&target));
        if (FAILED(hr) || !target) {
            Log(L"Target COM activation failed: HRESULT=" + HResultText(hr));
            return FAILED(hr) ? hr : E_NOINTERFACE;
        }

        Log(L"Forwarding ITerminalHandoff3 session to target CLSID " + GuidText(targetClsid));
        Log(L"Calling target->EstablishPtyHandoff.");
        hr = target->EstablishPtyHandoff(inPipe, outPipe, signal, reference, server, client, startupInfo);
        target->Release();

        if (FAILED(hr)) {
            *inPipe = nullptr;
            *outPipe = nullptr;
            Log(L"Target rejected terminal handoff: HRESULT=" + HResultText(hr));
        } else {
            Log(L"Target accepted terminal handoff.");
        }
        return hr;
    }

private:
    static std::wstring HResultText(HRESULT hr)
    {
        std::wostringstream stream;
        stream << L"0x" << std::hex << std::uppercase << std::setw(8)
               << std::setfill(L'0') << static_cast<unsigned long>(hr);
        return stream.str();
    }

    static std::wstring GuidText(REFGUID guid)
    {
        wchar_t text[64]{};
        StringFromGUID2(guid, text, ARRAYSIZE(text));
        return text;
    }

    std::atomic<ULONG> references_{1};
};

class BridgeClassFactory final : public IClassFactory
{
public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** object) override
    {
        if (!object) return E_POINTER;
        *object = nullptr;
        if (IsEqualIID(iid, IID_IUnknown) || IsEqualIID(iid, IID_IClassFactory)) {
            *object = static_cast<IClassFactory*>(this);
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }

    ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }
    ULONG STDMETHODCALLTYPE Release() override
    {
        ULONG remaining = --references_;
        if (remaining == 0) delete this;
        return remaining;
    }

    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* outer, REFIID iid, void** object) override
    {
        if (!object) return E_POINTER;
        *object = nullptr;
        if (outer) return CLASS_E_NOAGGREGATION;

        Log(L"BridgeClassFactory::CreateInstance invoked.");
        BridgeObject* instance = new (std::nothrow) BridgeObject();
        if (!instance) {
            Log(L"BridgeClassFactory::CreateInstance failed: E_OUTOFMEMORY.");
            return E_OUTOFMEMORY;
        }
        HRESULT hr = instance->QueryInterface(iid, object);
        Log(L"BridgeClassFactory::CreateInstance QueryInterface HRESULT=" +
            std::to_wstring(static_cast<unsigned long>(hr)));
        instance->Release();
        return hr;
    }

    HRESULT STDMETHODCALLTYPE LockServer(BOOL lock) override
    {
        if (lock) ++g_serverLocks;
        else --g_serverLocks;
        return S_OK;
    }

private:
    std::atomic<ULONG> references_{1};
};

int RunComServer()
{
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) {
        Log(L"CoInitializeEx failed: " + std::to_wstring(static_cast<unsigned long>(hr)));
        return 10;
    }

    // Use local COM security defaults while allowing normal same-user COM calls.
    HRESULT securityHr = CoInitializeSecurity(nullptr, -1, nullptr, nullptr,
        RPC_C_AUTHN_LEVEL_DEFAULT, RPC_C_IMP_LEVEL_IMPERSONATE, nullptr, EOAC_NONE, nullptr);
    if (FAILED(securityHr) && securityHr != RPC_E_TOO_LATE) {
        Log(L"CoInitializeSecurity failed: " + std::to_wstring(static_cast<unsigned long>(securityHr)));
        CoUninitialize();
        return 11;
    }

    BridgeClassFactory* factory = new (std::nothrow) BridgeClassFactory();
    if (!factory) {
        CoUninitialize();
        return 12;
    }

    CLSID clsid{};
    CLSIDFromString(kBridgeClsid, &clsid);
    DWORD registrationCookie = 0;
    hr = CoRegisterClassObject(clsid, factory, CLSCTX_LOCAL_SERVER,
        REGCLS_MULTIPLEUSE, &registrationCookie);
    factory->Release();
    if (FAILED(hr)) {
        Log(L"CoRegisterClassObject failed: " + std::to_wstring(static_cast<unsigned long>(hr)));
        CoUninitialize();
        return 13;
    }

    Log(L"COM bridge host started and is listening.");
    Log(L"COM class factory registered; waiting for activation requests.");
    MSG message{};
    while (GetMessageW(&message, nullptr, 0, 0) > 0) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }

    CoRevokeClassObject(registrationCookie);
    Log(L"COM bridge host stopping.");
    CoUninitialize();
    return 0;
}
}

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int)
{
    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (argv && argc >= 3 && _wcsicmp(argv[1], L"--probe-target") == 0) {
        HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        if (SUCCEEDED(hr)) {
            HRESULT probe = ProbeTarget(argv[2]);
            if (SUCCEEDED(probe)) Log(L"Target probe succeeded for " + std::wstring(argv[2]));
            else Log(L"Target probe failed for " + std::wstring(argv[2]) + L"; HRESULT=" + std::to_wstring(static_cast<unsigned long>(probe)));
            CoUninitialize();
            LocalFree(argv);
            return SUCCEEDED(probe) ? 0 : 20;
        }
        LocalFree(argv);
        return 21;
    }
    if (argv && argc >= 2 && _wcsicmp(argv[1], L"--version") == 0) {
        LocalFree(argv);
        return 0;
    }
    if (argv) LocalFree(argv);
    return RunComServer();
}
