$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$secureCpp = Join-Path $repoRoot 'windows\flutter\ephemeral\.plugin_symlinks\flutter_secure_storage_windows\windows\flutter_secure_storage_windows_plugin.cpp'
$secureCmake = Join-Path $repoRoot 'windows\flutter\ephemeral\.plugin_symlinks\flutter_secure_storage_windows\windows\CMakeLists.txt'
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
Write-Host 'Windows secure-storage compatibility patch applied; share_plus uses its maintained Windows implementation.'
