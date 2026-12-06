# Continuous integration

The `Windows x64 build` GitHub Actions workflow is defined in
`.github/workflows/windows-build.yml`.

It uses a Windows Server 2022 runner with Visual Studio 2022 C++ tools and
Windows SDK, and performs:

1. Portable adapter metadata checks (`tests/verify_metadata.py`).
2. PowerShell parser checks for `build.ps1` and `utb.ps1`.
3. x64 CMake configure using the Visual Studio generator.
4. MIDL generation and MSVC compilation of the COM host and proxy/stub.
5. Packaging of the binaries and runtime files into
   `UniversalTerminalBridge-windows-x64.zip`.

The ZIP is published as a GitHub Actions artifact for 14 days. Compilation
success does not establish runtime correctness; COM activation, proxy
marshalling, console-host selection, session forwarding, and rollback still
need tests on supported Windows versions.
