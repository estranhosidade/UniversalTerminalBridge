# Protocol notes

UTB follows Microsoft's Default Terminal Choice specification and the current Windows Terminal `ITerminalHandoff.idl` interface definition.

- Default-terminal design: <https://github.com/microsoft/terminal/blob/main/doc/specs/%23492%20-%20Default%20Terminal/spec.md>
- `ITerminalHandoff3`: <https://github.com/microsoft/terminal/blob/main/src/host/proxy/ITerminalHandoff.idl>
- Windows Terminal package registration: <https://github.com/microsoft/terminal/blob/main/src/cascadia/CascadiaPackage/Package.appxmanifest>
- Windows Terminal console host activation flow: <https://github.com/microsoft/terminal/blob/main/src/host/exe/exemain.cpp>

The interface carries Windows system handles. The `system_handle` MIDL annotations are essential; replacing them with `ULONG_PTR` or serializing handle values as text would be incorrect. UTB generates a dedicated proxy/stub DLL for the interface and registers it per user only when the relevant interface proxy registration is absent.

UTB deliberately does not implement `IConsoleHandoff` in this prototype. It expects a registered console host to complete the first delegation stage, then routes the terminal-UI handoff.
