# Universal Terminal Bridge (UTB)

**A per-user Windows default-terminal router for terminal emulators that implement Microsoft's `ITerminalHandoff3` COM protocol.**

UTB sits between Windows' console host and the selected terminal provider. Windows delegates a console session to UTB; UTB activates the configured terminal adapter and forwards the original COM handoff, including the ConPTY handles and startup information. It does not start a replacement shell and does not rewrite `.bat`, `.cmd`, or `.ps1` file associations.

> **Prototype status:** this repository contains the native COM router, a generated proxy/stub build, and a PowerShell installation/selection manager. It has not been compiled or tested on Windows in this environment. Treat it as an engineering prototype, not a production installer. The Windows Terminal target is the first intended end-to-end test. WezTerm and Tabby require their own working adapter implementations as explained below.

## What this gives us

- One Windows-side COM bridge, independent of a specific terminal emulator.
- A configurable target CLSID, so different compatible terminal providers can be selected without changing the Windows registration again.
- A common adapter contract: `ITerminalHandoff3`.
- A per-user installation under `HKCU`; no administrator rights or HKLM changes are intended.
- A reversible manager that saves the prior `DelegationTerminal` setting and only removes registrations owned by UTB.

## Requirements

- Windows 11, or Windows 10 22H2 with the May 23, 2023 update (KB5026435) or later.
- 64-bit Windows.
- Visual Studio 2022 with **Desktop development with C++**, Windows SDK, MIDL, and CMake tools to build the native pieces.
- PowerShell 5.1 or PowerShell 7 on Windows.
- A console host registered in `HKCU\Console\%%Startup\DelegationConsole` (normally provided by Windows Terminal/OpenConsole).
- A target terminal that implements and registers `ITerminalHandoff3`.

Microsoft documents default terminal support for Windows 11 and Windows 10 22H2 after KB5026435: <https://learn.microsoft.com/windows/terminal/install>.

## Build

### GitHub Actions (recommended for the first compile)

The `Windows x64 build` workflow runs on a Windows Server 2022 GitHub-hosted runner. It checks the adapter metadata and PowerShell syntax, configures the Visual Studio 2022 x64 toolchain, compiles the COM host and proxy/stub, then uploads `UniversalTerminalBridge-windows-x64.zip` as a workflow artifact. Run it with **Actions → Windows x64 build → Run workflow**, or push a commit / open a pull request.

The artifact is a build result, not a signed installer. Runtime COM handoff still requires testing on a Windows machine.

### Build locally

Open **Developer PowerShell for Visual Studio 2022** in this folder:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\build.ps1
```

The build generates the MIDL header/proxy sources, compiles `UniversalTerminalBridgeHost.exe` and `UniversalTerminalBridgeProxy.dll`, and places both in `dist\`.

## First test: Windows Terminal as the routed target

Keep Windows Terminal installed. First verify that it is the current default terminal (so its OpenConsole console-host registration is present). Then:

```powershell
.\utb.ps1 adapters
.\utb.ps1 status
.\utb.ps1 install windows-terminal
```

The `install` command probes the target COM class before modifying the default. It leaves `DelegationConsole` alone unless `-ConsoleClsid` is explicitly supplied. It then sets `DelegationTerminal` to UTB's own CLSID. Windows Terminal remains the actual renderer; UTB simply forwards the handoff.

To select another compatible terminal:

```powershell
.\utb.ps1 set-target {YOUR-ADAPTER-CLSID}
```

The adapter must already be installed, registered, and implement `ITerminalHandoff3`. The manager probes the CLSID before saving it.

To temporarily stop routing through UTB:

```powershell
.\utb.ps1 disable
```

To remove its registry registrations and restore the previous default:

```powershell
.\utb.ps1 uninstall
```

The `dist` binaries are not deleted by uninstall

## I