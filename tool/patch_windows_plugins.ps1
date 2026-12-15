$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$secureCpp = Join-Path $repoRoot 'windows\flutter\ephemeral\.plugin_symlinks\flutter_secure_storage_windows\windows\flutter_secure_storage_windows_plugin.cpp'
$secureCmake = Join-Path $repoRoot 'windows\flutter\ephemeral\.plugin_symlinks\flutter_secure_storage_windows\windows\CMakeLists.txt'
$shareHeader = Join-Path $repoRoot 'windows\flutter\ephemeral\.plugin_symlinks\share_plus\windows\share_plus_windows_plugin.h'
$shareCmake = Join-Path $repoRoot 'windows\flutter\ephemeral\.plugin_symlinks\share_plus\windows\CMakeLists.txt'
$shareVector = Join-Path $repoRoot 'windows\flutter\ephemeral\.plugin_symlinks\share_plus\windows\vector.h'
function Write-Utf8NoBom([string]$Path, [string]$Content) {
    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.UTF8Encoding]::new($false))
}
if (-not (Test-Path $secureCmake) -or -not (Test-Path $secureCpp)) {
    throw 'flutter_secure_storage_windows sources not found. Run flutter pub get first.'
}
$cmake = [System.IO.File]::ReadAllText($secureCmake)
if ($cmake -notmatch '(?m)target_compile_options\(\$\{PLUGIN_NAME\} PRIVATE /permissive\)') {
    $anchor = 'apply_standard_settings(${PLUGIN_NAME})'
    if (-not $cmake.Contains($anchor)) { throw 'Could not locate secure-storage CMake target settings anchor.' }
    $cmake = $cmake.Replace($anchor, $anchor + "`r`nif(MSVC)`r`n  target_compile_options(`${PLUGIN_NAME} PRIVATE /permissive)`r`nendif()")
}
Write-Utf8NoBom $secureCmake $cmake
$source = [System.IO.File]::ReadAllText($secureCpp)
$oldForms = @('std::string target_name(CW2A(pcred->TargetName));','std::string target_name = CW2A(pcred->TargetName);')
$newForm = "CW2A target_name_ansi(pcred->TargetName);`r`nstd::string target_name(static_cast<LPCSTR>(target_name_ansi));"
foreach ($old in $oldForms) { if ($source.Contains($old)) { $source = $source.Replace($old, $newForm); break } }
Write-Utf8NoBom $secureCpp $source

# share_plus currently declares a class member with a redundant class
# qualifier. MSVC 2026 rejects it with C4596 under strict conformance; its
# vendored WRL vector helper also relies on permissive lookup of a dependent
# base type. Apply a narrowly scoped compatibility option to this plugin only.
if (-not (Test-Path $shareCmake) -or -not (Test-Path $shareHeader) -or -not (Test-Path $shareVector)) {
    throw 'share_plus Windows sources not found. Run flutter pub get first.'
}
$shareCmakeContent = [System.IO.File]::ReadAllText($shareCmake)
if ($shareCmakeContent -notmatch '(?m)target_compile_options\(\$\{PLUGIN_NAME\} PRIVATE /permissive\)') {
    $shareAnchor = 'apply_standard_settings(${PLUGIN_NAME})'
    if (-not $shareCmakeContent.Contains($shareAnchor)) { throw 'Could not locate share_plus CMake target settings anchor.' }
    $shareCmakeContent = $shareCmakeContent.Replace($shareAnchor, $shareAnchor + "`r`nif(MSVC)`r`n  target_compile_options(`${PLUGIN_NAME} PRIVATE /permissive)`r`nendif()")
}
Write-Utf8NoBom $shareCmake $shareCmakeContent

$header = [System.IO.File]::ReadAllText($shareHeader)
$header = $header.Replace('static std::wstring SharePlusWindowsPlugin::Utf16FromUtf8(std::string string);', 'static std::wstring Utf16FromUtf8(std::string string);')
Write-Utf8NoBom $shareHeader $header

$vector = [System.IO.File]::ReadAllText($shareVector)
$vector = $vector.Replace('template <typename T> struct DefaultVectorTraits : public ElementTraits<T> {', "template <typename T> struct DefaultVectorTraits : public ElementTraits<T> {`r`n  using ElementType = typename ElementTraits<T>::ElementType;")
Write-Utf8NoBom $shareVector $vector
Write-Host 'Windows secure-storage and share_plus MSVC compatibility patches applied.'
