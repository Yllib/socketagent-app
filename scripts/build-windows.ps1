# -SkipChecks builds without the analyzer and the Windows test groups. Test
# packages use it after the full suite ran elsewhere; releases never do.
# -Profiling makes a profile-mode build for measuring performance and stops
# before packaging. Run its socketagent.exe from the build folder; it reads
# engine switches from FLUTTER_ENGINE_SWITCHES and serves the Dart VM service.
param([switch]$SkipChecks, [switch]$Profiling)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$flutter = 'C:/Users/billy/Downloads/flutter/flutter/bin/flutter.bat'
if ($env:SOCKETAGENT_FLUTTER) { $flutter = $env:SOCKETAGENT_FLUTTER }
Set-Location $root
# flutter_tts and WebView2 use NuGet during their native Windows builds.
$toolDir = Join-Path $env:LOCALAPPDATA 'SocketAgent/build-tools'
New-Item -ItemType Directory -Force $toolDir | Out-Null
$nuget = Join-Path $toolDir 'nuget.exe'
if (-not (Test-Path $nuget)) {
  Invoke-WebRequest 'https://dist.nuget.org/win-x86-commandline/v6.14.0/nuget.exe' -OutFile $nuget
}
$signature = Get-AuthenticodeSignature $nuget
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
  throw 'NuGet did not have a valid Microsoft signature'
}
$env:PATH = "$toolDir;$env:PATH"
& $flutter pub get
if ($LASTEXITCODE) { throw 'Dependency resolution failed' }
if (-not $SkipChecks) {
  & $flutter test test/windows_preferences_worker_test.dart
  if ($LASTEXITCODE) { throw 'Windows preferences worker tests failed' }
  & $flutter analyze --no-fatal-infos --no-fatal-warnings
  if ($LASTEXITCODE) { throw 'Flutter analysis failed' }
  & $flutter test test/codex_subagent_lifecycle_test.dart test/session_details_page_test.dart test/desktop_composer_keys_test.dart test/chat_history_pagination_test.dart test/anchored_action_menu_test.dart test/desktop_window_frame_test.dart test/paywall_screen_test.dart test/config_import_access_test.dart test/desktop_split_view_test.dart test/desktop_navigation_test.dart test/windows_local_server_test.dart test/desktop_qr_import_test.dart test/server_config_test.dart test/notification_session_target_test.dart test/desktop_tts_test.dart test/model_archive_test.dart test/speech_recognition_test.dart test/voice_speech_screen_test.dart test/background_json_store_test.dart test/session_transcript_cache_test.dart test/transcript_cache_consistency_test.dart test/condensed_tool_usage_test.dart test/message_reconciliation_test.dart test/socket_frame_decoder_test.dart test/socket_frame_delivery_test.dart test/websocket_service_test.dart test/desktop_startup_test.dart test/session_list_loader_test.dart test/session_list_delivery_test.dart test/session_run_stats_test.dart test/session_scheduled_tasks_test.dart test/scheduled_task_cache_test.dart test/scheduled_task_unread_test.dart test/scheduled_task_update_test.dart
  if ($LASTEXITCODE) { throw 'Desktop tests failed' }
  & $flutter test --concurrency=1 test/transfer_history_routing_test.dart test/transfer_history_test.dart test/session_teleport_test.dart test/session_list_controls_test.dart test/outgoing_queue_notice_test.dart test/outgoing_delivery_test.dart
  if ($LASTEXITCODE) { throw 'Transfer and session UI tests failed' }
  & $flutter test --dart-define=SOCKETAGENT_DISTRIBUTION=windows test/desktop_update_test.dart test/app_distribution_test.dart test/settings_v2_screen_test.dart test/backend_sign_in_test.dart test/codex_sign_in_callback_test.dart
  if ($LASTEXITCODE) { throw 'Desktop update tests failed' }
}
if ($Profiling) {
  & $flutter build windows --profile --dart-define=SOCKETAGENT_DISTRIBUTION=windows
  if ($LASTEXITCODE) { throw 'Windows profile build failed' }
  "Profile build: $(Join-Path $root 'build/windows/x64/runner/Profile')"
  exit 0
}
& $flutter build windows --release --dart-define=SOCKETAGENT_DISTRIBUTION=windows
if ($LASTEXITCODE) { throw 'Windows build failed' }
$release = Join-Path $root 'build/windows/x64/runner/Release'
# Both preferences and encrypted credentials derive their directory from these
# compiled resources. Check the actual executable before packaging an upgrade.
$identity = (Get-Item (Join-Path $release 'socketagent.exe')).VersionInfo
if ($identity.CompanyName -cne 'Rubano Enterprises, LLC' -or $identity.ProductName -cne 'SocketAgent') {
  throw 'Windows profile identity changed; this would disconnect existing computers and settings.'
}
if ($identity.FileDescription -cne 'SocketAgent Desktop') {
  throw 'Windows display name must be SocketAgent Desktop.'
}
foreach ($required in @('socketagent.exe', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin')) {
  if (!(Test-Path (Join-Path $release $required))) { throw "Incomplete Windows bundle: $required is missing" }
}
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$crt = Get-ChildItem "$vs/VC/Redist/MSVC/*/x64/Microsoft.VC143.CRT" -Directory | Sort-Object FullName -Descending | Select-Object -First 1
if (!$crt) { throw 'Visual C++ runtime redistributables were not found' }
Copy-Item "$($crt.FullName)/*.dll" $release -Force
$packageDir = Join-Path $root 'build/windows/packages'
New-Item -ItemType Directory -Force $packageDir | Out-Null
Copy-Item "$PSScriptRoot/install-windows-app.ps1" $release -Force
Copy-Item "$PSScriptRoot/install-windows-app.cmd" $release -Force
Copy-Item "$PSScriptRoot/WINDOWS-README.txt" "$release/README.txt" -Force
Remove-Item "$release/socketagent.exp", "$release/socketagent.lib" -ErrorAction SilentlyContinue
# The desktop installer downloads this zip from the GitHub release, so it is
# the only artifact an app release needs (see build-windows-installer.ps1).
Compress-Archive -Path "$release/*" -DestinationPath "$packageDir/SocketAgent-windows-x64.zip" -Force
