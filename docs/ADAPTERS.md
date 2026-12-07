# Writing terminal adapters

A terminal adapter is a COM local-server class that implements Microsoft's `ITerminalHandoff3` interface and registers a CLSID. UTB needs only that CLSID; it does not need to know whether the terminal is implemented in Rust, C++, C#, Electron, or another stack.

## Adapter responsibilities

The adapter must:

1. Register an out-of-process COM class under its own CLSID.
2. Implement `ITerminalHandoff3` and accept the `EstablishPtyHandoff` call.
3. Create the terminal-side I/O pipes and return the ConPTY-side pipe handles in the `[out]` parameters.
4. Attach those terminal-side handles to an existing/new terminal tab or window.
5. Use `signal`, `reference`, `server`, and `client` handles according to the Windows Terminal protocol; do not treat them as opaque numbers that can be persisted or reused after the session ends.
6. Read startup metadata such as title and initial dimensions.
7. Handle close, resize, EOF, process exit, and cancellation without leaking handles.

The COM interface definitions and parameter direction/handle types must match Microsoft's IDL exactly. A terminal should not register an arbitrary CLSID that merely returns `S_OK`; it must genuinely own the other side of the terminal pipes.

## Windows Terminal

Windows Terminal's Stable, Preview, and Canary packages all implement `ITerminalHandoff3`. Each branded package has its own terminal CLSID and paired console-host CLSID:

| Package | Terminal CLSID (`DelegationTerminal`) | Console CLSID (`DelegationConsole`) |
|---|---|---|
| Stable | `{E12CFF52-A866-4C77-9A90-F570A7AA2C6B}` | `{2EACA947-7F5F-4CFA-BA87-8F7FBEEFBE69}` |
| Preview | `{86633F1F-6454-40EC-89CE-DA4EBA977EE2}` | `{06EC847C-C0A5-46B8-92CB-7C92F6E35CD5}` |
| Canary | `{1706609C-A4CE-4C0D-B7D2-C19BF66398A5}` | `{A854D02A-F2FE-44A5-BB24-D03F4CF830D4}` |

Use the adapter id matching the package selected as the Windows default terminal. UTB checks that the registered console CLSID matches the selected package before it changes the default-terminal value. Canary is a fast-moving pre-release channel and may change independently of Stable.

## WezTerm

A WezTerm implementation attempt added a Windows `terminal-host` feature, raw ConPTY handle adoption, COM registration, and a terminal CLSID `{8B7D4E2A-3F5C-4D1B-9A6E-7C2B5F8D1E4A}`. The associated PR was closed unmerged. That implementation is a valuable reference, but a normal WezTerm release does not thereby gain the feature. A compatible WezTerm build/fork must include and register the implementation before UTB can route to it.

References:
- <https://github.com/wezterm/wezterm/issues/7534>
- <https://github.com/wezterm/wezterm/pull/7881>

## Tabby

Tabby needs its own adapter. The likely design is a small native Node addon/companion that receives the COM handoff, transfers the pipe handles into the Tabby process using a secure local IPC channel and Windows handle duplication, then exposes a duplex stream to a Tabby extension. The extension would open an xterm.js tab and connect the stream to its input/output events.

The key engineering task is adopting the *existing* console session; starting a second `node-pty` child process is not equivalent. The upstream `node-pty` handoff proposal discussed in Tabby issue #4882 was not merged into `microsoft/node-pty`; its PR #716 was closed unmerged. Tabby integration therefore needs native work, not only a plugin manifest.

References:
- <https://github.com/Eugeny/tabby/issues/4882>
- <https://github.com/microsoft/node-pty/pull/716>
- <https://github.com/ysc3839/node-terminal-handoff>

## Custom adapters

Once a terminal's COM adapter is registered, validate it with:

```powershell
.\utb.ps1 set-target {YOUR-ADAPTER-CLSID}
```

UTB probes the requested CLSID for `ITerminalHandoff3` before saving it. If the COM class isn't registered, the probe fails and the current target is left unchanged.
