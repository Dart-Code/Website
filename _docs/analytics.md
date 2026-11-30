---
title: Analytics collected by the Dart-Code extension
---

The Dart-Code extension collects some basic analytics to help understand how users are using the extension and with which VS Code and SDK versions.

These analytics are separate to analytics sent by VS Code itself (to Microsoft) and analytics sent by other tools that the extension calls (such as `dart` and `flutter` which may send analytics to Google).

You can see all analytics sent by the extension (along with others) in the Telemetry output pane (see [VS Code docs](https://code.visualstudio.com/docs/getstarted/telemetry#_output-channel-for-telemetry-events)).

This information is also available in [telemetry.json](https://github.com/Dart-Code/Dart-Code/blob/master/extensions/dart/telemetry.json) in the extension, which can be extracted for all extensions from VS Code using the `code --telemetry` command (see [VS Code docs](https://code.visualstudio.com/docs/getstarted/telemetry#_viewing-all-telemetry-events)).

# Opting Out

The extension uses the VS Code telemetry settings for enabling/disabling analytics. More information is available [in the VS Code docs](https://code.visualstudio.com/docs/getstarted/telemetry#_disable-telemetry-reporting).

Additionally, analytics will be disabled if you have opted-out using the legacy `"dart.analytics": false` setting.

# Events

The following events are recorded by the Dart-Code extension:

- `Extension_Activated`
- `Extension_Restart`
  In addition to the common properties below, this event includes the following properties:
   - `reason`: The reason the extension restarted
- `Extension_Deactivate`
  In addition to the common properties below, this event includes the following properties:
   - `sessionDurationSeconds`: Duration in seconds of the extension session that just ended
   - `totalSessionDurationSeconds`: Duration in seconds of the overall session which may have included internal restarts
- `SdkDetectionFailure`
- `Debugger_Activated`
  In addition to the common properties below, this event includes the following properties:
   - `debuggerPreference`: Whether debugging is to to 'just my code', or includes external package and SDK sources
   - `debuggerType`: The type (Dart, Flutter, DartTest, FlutterTest) of debug session being started
   - `debuggerRunType`: Whether the debug session is Run (without Debugging) or Debug
   - `debuggerAdapterType`: Whether debugging is using the SDK or legacy debug adapter implementation
   - `debuggerExceptionBreakMode`: Which pause-on-exception settings are used while debugging
- `DevTools_Opened`
- `FlutterSurvey_Shown`
- `FlutterSurvey_Clicked`
- `FlutterSurvey_Dismissed`
- `FlutterOutline_FirstInteracted`
- `Command_AddSdkToPath`
  In addition to the common properties below, this event includes the following properties:
   - `addSdkToPathResult`: Whether the request to add the SDK to path was successful
- `Command_CloneSdk`
  In addition to the common properties below, this event includes the following properties:
   - `cloneSdkResult`: Whether the request to clone the SDK using Git was successful
- `ExtensionRecommendation_Shown`
  In addition to the common properties below, this event includes the following properties:
   - `data`: The identifier of the extension that was promoted
- `ExtensionRecommendation_Accepted`
  In addition to the common properties below, this event includes the following properties:
   - `data`: The identifier of the extension that was installed from the promotion notification
- `ExtensionRecommendation_Rejected`
  In addition to the common properties below, this event includes the following properties:
   - `data`: The identifier of the extension that was rejected from the promotion notification
- `Command_DartNewProject`
- `Command_FlutterNewProject`
- `Command_AddDependency`
- `Command_RestartAnalyzer`
- `Command_ForceReanalyze`
- `Error_FlutterDaemonTimeout`
  In addition to the common properties below, this event includes the following properties:
   - `data`: The identifier of the request method that was timed out
- `AnalysisServer_Terminate`
  In addition to the common properties below, this event includes the following properties:
   - `exitCode`: The exit code of the analysis server process
   - `sessionDurationSeconds`: Duration in seconds of the analysis server session that just ended

# Common Properties

The following properties are included in all events:

 - `common.vscodemachineid`: An identifier provided by VS Code to relate coding sessions from the same installation together
 - `common.extname`: The name of the Dart extension
 - `common.extversion`: The version of the Dart extension
 - `common.vscodeversion`: The version of VS Code running the extension
 - `isDevExtension`: Whether the extension is running in development mode (this usually means running from source checked out from the Dart Code repo)
 - `onlyAnalyzeProjectsWithOpenFiles`: Whether analysis is restricted to projects with open files
 - `showTodos`: Whether TODOs in Dart code are being shown in the Problems list
 - `analyzerProtocol`: Whether the Dart analysis server is running using the LSP or Legacy communication protocol
 - `formatter`: Whether the formatter is enabled, enabled-on-save, disabled, or set to something other than the Dart SDK formatter
 - `flutterVersion`: Which version of the Flutter SDK is being used
 - `flutterExtension`: Whether the Flutter extension is installed
 - `flutterUiGuides`: Whether the Flutter 'UI Guides' are enabled and which kind of updates they are configured to use
 - `platform`: The platform/OS the extension is running on
 - `appName`: The name of the editor application (usually VS Code, but could be another editor that runs VS Code extensions such as from open-vsix)
 - `hostKind`: A combination of the 'remoteName' and 'appHost' strings from VS Code (such as 'desktop', 'desktop-dev-container' or 'codespaces')
 - `dartVersion`: Which version of the Dart SDK is being used
 - `workspaceType`: Which type of project(s) are in the current workspace (Dart, Flutter)
 - `closingLabels`: Whether Dart's 'closing labels' hints are enabled
 - `flutterHotReloadOnSave`: Whether hot-reload-on-save is enabled
 - `language`: The user's language as reported by VS Code
