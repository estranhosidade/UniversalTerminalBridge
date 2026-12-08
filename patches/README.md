# Server-process lifetime patch

This patch applies to the terminal-agnostic source archive supplied for review, specifically `native/src/TerminalAdapter.cpp`.

It retains a duplicate of the ConPTY server process handle and watches it alongside the original console client process. The relay session is stopped when either process exits, and wait failures are logged.

**Important:** the current `main` branch is an earlier COM-router implementation and does not contain this `TerminalAdapter.cpp` file. This patch is therefore stored as a review artifact; it is not claimed to apply directly to `main`. Apply it only after integrating the corresponding terminal-agnostic source tree.

The patch was checked with `git apply --check` and applied successfully to the uploaded source archive's matching `TerminalAdapter.cpp`. It has not yet been compiled with MSVC or tested on Windows.
