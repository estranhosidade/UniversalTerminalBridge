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

UTB supports the Stable, Preview, and Canary Windows Terminal packages. Select the adapter matching the package you have set as the Windows default terminal:

```powershell
.\utb.ps1 adapters
.\utb.ps1 status
.\utb.ps1 install windows-terminal
# or: .\utb.ps1 install windows-terminal-preview
# or: .\utb.ps1 install windows-terminal-canary
```

The manager validates the paired `DelegationConsole` CLSID for each branded package before making changes. It probes the target COM class for `ITerminalHandoff3` before modifying the default, then sets `DelegationTerminal` to UTB's own CLSID while leaving `DelegationConsole` unchanged. The selected Windows Terminal package remains the renderer; UTB forwards the handoff.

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

The `dist` binaries are not deleted by uninstall.

## Important limitations

- UTB is a **router**, not a terminal emulator. It cannot make a terminal compatible merely by registering a CLSID.
- Windows Terminal is the first intended target because it already implements the protocol.
- The WezTerm handoff implementation referenced in the project's adapter catalogue was submitted as a PR and was not merged. A stock WezTerm installation must not be assumed to support it.
- Tabby does not have a verified `ITerminalHandoff3` COM adapter in this project. Tabby needs a native adapter that adopts the external pipes and connects them to an xterm.js tab. Its existing PTY integration cannot be assumed to support this operation without changes.
- The first prototype routes the `ITerminalHandoff3` stage. It expects the console-host stage (`DelegationConsole`) to be provided by an existing OpenConsole/Windows Terminal installation. It does not implement `IConsoleHandoff` or bundle Microsoft's OpenConsole executable.
- Elevated processes, legacy console clients, unusual COM activation contexts, multiple concurrent sessions, and failure fallback need real Windows testing.
- UTB is not yet packaged as MSIX, so its manager sets the current user's `DelegationTerminal` registry value directly. UTB itself may not appear as a separate choice in the Windows Settings dropdown.

## Project layout

- `native/idl/TerminalHandoff.idl` — protocol interface definitions used to generate the proxy/stub.
- `native/src/BridgeHost.cpp` — out-of-process COM host that forwards handoff calls to the configured adapter CLSID.
- `native/CMakeLists.txt` — MIDL and MSVC build.
- `utb.ps1` — per-user install, target selection, status, disable, and uninstall manager.
- `adapters/adapters.json` — known adapter status and CLSIDs.
- `docs/` — protocol, adapter, and safety details.

## License

UTB source is MIT-licensed. The handoff interface shape and identifiers are reproduced from Microsoft's MIT-licensed Windows Terminal source; see `THIRD_PARTY.md`.
