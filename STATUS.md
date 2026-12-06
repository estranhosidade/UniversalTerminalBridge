# Implementation status (0.1.0 prototype)

| Component | Status |
|---|---|
| Generic COM router for `ITerminalHandoff3` | Source implemented; not yet compiled/tested on Windows |
| Dedicated MIDL proxy/stub generation | Build definition included; not yet verified with the target Windows SDK |
| Per-user COM/registry manager | PowerShell implementation included; not yet run on Windows |
| Windows Terminal target | Native provider exists; first integration test pending |
| WezTerm target | Experimental external implementation required; not stock-compatible |
| Tabby target | Adapter not implemented |
| MSIX package / Windows Settings UI listing | Not implemented |
| `IConsoleHandoff` first-stage host | Not implemented; existing OpenConsole registration is required |
| Elevated-console handoff | Not verified |
| Production signing / installer | Not implemented |

This is a source prototype, not a compiled release. Do not enable it on a machine where you cannot recover the Windows default-terminal registration. Use `uninstall` to restore the saved previous `DelegationTerminal` value.
