# Architecture

## Why a router

The Windows default-terminal feature is a two-stage delegation model:

1. `DelegationConsole` selects the console-host implementation (commonly OpenConsole.exe).
2. `DelegationTerminal` selects the terminal UI provider.

UTB participates only in stage 2. It registers an out-of-process COM class and becomes the value of `DelegationTerminal`. When OpenConsole calls `ITerminalHandoff3::EstablishPtyHandoff`, UTB activates the configured terminal adapter's COM class, queries `ITerminalHandoff3`, and forwards the exact call and parameters. The target creates/owns the UI-side terminal pipes and returns the ConPTY-side handles; UTB passes the returned handles back through its own COM call.

This makes UTB independent of the terminal rendering engine. The target adapter remains responsible for rendering terminal output, sending keyboard/mouse input, resizing, and respecting process/session lifetime.

## Runtime sequence

```mermaid
sequenceDiagram
    participant App as Console application
    participant OS as Windows / conhost
    participant OC as OpenConsole console host
    participant UTB as UTB COM router
    participant Adapter as Selected terminal adapter
    participant UI as Terminal window/tab

    App->>OS: Start console process
    OS->>OC: Delegate console-host stage
    OC->>UTB: ITerminalHandoff3::EstablishPtyHandoff
    UTB->>Adapter: Activate target CLSID + forward handoff
    Adapter->>UI: Attach original process session
    Adapter-->>UTB: Return ConPTY pipe handles
    UTB-->>OC: Return the same pipe handles
    OC-->>App: Complete console connection
```

## Stable interface contract

The router targets `ITerminalHandoff3` (`{6F23DA90-15C5-4203-9DB0-64E73F1B1B00}`) and responds to `IDefaultTerminalMarker` (`{746E6BC0-AB05-4E38-AB14-71E86763141F}`). The interface definitions are in `native/idl/TerminalHandoff.idl`.

The handles are COM system handles annotated by handle type (`sh_pipe`, `sh_file`, `sh_process`). They are not ordinary integer identifiers and must be marshalled using the Windows Terminal-compatible proxy/stub. The native build generates a dedicated proxy DLL from the interface definition.

## Why the bridge does not spawn cmd.exe or PowerShell

The OS already started the process and established the console session. Recreating the process would lose original process identity, inherited handles, working directory semantics, parent/child relationships, console control events, and other startup details. UTB forwards the original session instead.

## Failure behavior

If the target CLSID is missing, cannot be activated, does not expose `ITerminalHandoff3`, or rejects the handoff, UTB returns the failure HRESULT. It does not silently launch a second shell. The first version has no fallback-to-another-terminal policy because retrying a partially completed handoff needs careful testing.
