---
title: Running vs Debugging
---

VS Code provides two ways to start your app: **Run > Start Debugging** (`F5`) and **Run > Run Without Debugging** (`Ctrl`+`F5`). In a `launch.json` configuration the `noDebug` flag selects between them (`false` = Debug, `true` = Run Without Debugging).

* TOC
{:toc}

## What "Run Without Debugging" means

When running without debugging, Dart Code does not connect the debugger to the Dart VM Service. This is different from simply running with no breakpoints set — anything that requires the VM Service is unavailable:

- Breakpoints (they will appear unbound)
- Breaking on unhandled exceptions
- Pausing and stepping through code
- Expression evaluation in the Debug Console and Watch window
- `dart:developer` `debugger()` calls and `log()` output routing
- Navigating to source locations from `ToolEvents`

Because breakpoints can be toggled on/off in the UI at any time (even while a session is running), Run mode disables the entire debug connection rather than only disabling the individual features you might toggle.

## Flutter apps

For Flutter apps running without debugging, the debug adapter still connects to the VM Service *for tooling purposes only* — the session remains in Run mode in VS Code. This preserves features such as hot reload on save and source navigation from the Widget Inspector, while debugger functionality (breakpoints, stepping, expression evaluation) stays unavailable.

## Tests

`dart test` and `flutter test` behave differently when running on a folder:

- `dart test` runs all files as isolates inside a single VM, so a folder run can still be debugged.
- `flutter test` spawns a separate VM Service session per file. Because the debug adapter attaches to at most one VM Service session per debug session, running a Flutter **folder** of tests always runs without debugging, even if you chose Start Debugging.

Individual Flutter test files can be debugged normally.

## Choosing between Run and Debug

Use **Run Without Debugging** when you want the fastest startup and do not need breakpoints, evaluation, or exception pauses — for example when running a build to check UI behavior. Use **Start Debugging** whenever you need to inspect state, break on errors, or evaluate expressions while the app runs.
