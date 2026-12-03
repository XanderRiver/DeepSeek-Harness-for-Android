# DeepSeek Harness for Android — 无 Gradle 构建脚本
# 用法:  pwsh -File .\build.ps1
# 依赖:  JDK 8+ (需 javac/jar/keytool)、Android build-tools (aapt2/d8/zipalign/apksigner)、android.jar
# 路径可通过环境变量覆盖: ANDROID_BUILD_TOOLS / ANDROID_JAR / JAVA_HOME / ANDROID_HOME

$ErrorActionPreference = "Continue"

$root = $PSScriptRoot
$apkDir = "$root\apk"
$out = "$root\dist"

function Resolve-BuildTools {
    if ($env:ANDROID_BUILD_TOOLS -and (Test-Path "$env:ANDROID_BUILD_TOOLS\aapt2.exe")) { return $env:ANDROID_BUILD_TOOLS }
    if (Test-Path "$root\build-tools\android-14\aapt2.exe") { return "$root\build-tools\android-14" }
    $sdkRoots = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, "$env:LOCALAPPDATA\Android\Sdk") | Where-Object { $_ -and (Test-Path "$_\build-tools") }
    foreach ($sdk in $sdkRoots) {
        $cand = Get-ChildItem "$sdk\build-tools" -Directory -ErrorAction SilentlyContinue |
            Sort-Object { [version]($_.Name -replace '[^0-9.].*$', '') } -Descending | Select-Object -First 1
        if ($cand -and (Test-Path "$($cand.FullName)\aapt2.exe")) { return $cand.FullName }
    }
    throw "找不到 Android build-tools。设置 ANDROID_BUILD_TOOLS 指向含 aapt2.exe 的目录。"
}

function Resolve-AndroidJar {
    if ($env:ANDROID_JAR -and (Test-Path $env:ANDROID_JAR)) { return $env:ANDROID_JAR }
    if (Test-Path "$root\platform-34\android-34\android.jar") { return "$root\platform-34\android-34\android.jar" }
    $sdkRoots = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, "$env:LOCALAPPDATA\Android\Sdk") | Where-Object { $_ -and (Test-Path "$_\platforms") }
    foreach ($sdk in $sdkRoots) {
        $cand = Get-ChildItem "$sdk\platforms" -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1
        if ($cand -and (Test-Path "$($cand.FullName)\android.jar")) { return "$($cand.FullName)\android.jar" }
    }
    throw "找不到 android.jar。设置 ANDROID_JAR 指向它。"
}

function Resolve-JavaHome {
    if ($env:JAVA_HOME -and (Test-Path "$env:JAVA_HOME\bin\javac.exe")) { return $env:JAVA_HOME }
    foreach ($p in @("C:\Program Files\Java\jdk-21.0.11", "C:\Program Files\Java\jdk-17", "C:\Program Files\Android\Android Studio\jbr")) {
        if (Test-Path "$p\bin\javac.exe") { return $p }
    }
    $javac = Get-Command javac.exe -ErrorAction SilentlyContinue
    if ($javac) { return (Split-Path (Split-Path $javac.Source -Parent) -Parent) }
    throw "找不到 JDK。设置 JAVA_HOME。"
}

$bt = Resolve-BuildTools
$androidJar = Resolve-AndroidJar
$javaHome = Resolve-JavaHome

Write-Host "build-tools : $bt"
Write-Host "android.jar : $androidJar"
Write-Host "java home   : $javaHome"

$env:JAVA_HOME = $javaHome
$env:PATH = "$javaHome\bin;$bt;$env:PATH"

function Build-Apk {
    param(
        [string]$Name,
        [string]$Manifest,
        [string[]]$Sources,
        [string]$AssetsDir,
        [string]$Artifact = "$Name.apk"
    )

    Write-Host ""
    Write-Host "########## $Name ##########" -ForegroundColor Magenta
    $work = "$out\.work\$Name"
    if (Test-Path $work) { Remove-Item $work -Recurse -Force }
    New-Item -ItemType Directory -Path $work -Force | Out-Null

    Write-Host "=== 0/6 aapt2 compile res ===" -ForegroundColor Cyan
    $resDir = "$apkDir\res"
    $resZip = "$work\res.zip"
    if (-not (Test-Path $resDir)) { throw "res dir missing: $resDir (run tools\gen-icons.ps1 first)" }
    & "$bt\aapt2.exe" compile --dir $resDir -o $resZip
    if ($LASTEXITCODE -ne 0) { throw "aapt2 compile failed: $LASTEXITCODE" }
    Write-Host "  res.zip $((Get-Item $resZip).Length) bytes"

    Write-Host "=== 1/6 aapt2 link ===" -ForegroundColor Cyan
    $linkArgs = @(
        "link",
        "-o", "$work\base.apk",
        "-I", $androidJar,
        "--manifest", $Manifest,
        "--min-sdk-version", "26",
        "--target-sdk-version", "34",
        "-R", $resZip,
        "--java", "$work\generated",
        "--auto-add-overlay"
    )
    if ($AssetsDir -and (Test-Path $AssetsDir)) {
        Get-ChildItem $AssetsDir | ForEach-Object { Write-Host "  asset: $($_.Name) $($_.Length) bytes" }
        $linkArgs += @("-A", $AssetsDir)
    }
    & "$bt\aapt2.exe" @linkArgs
    if ($LASTEXITCODE -ne 0) { throw "aapt2 link failed: $LASTEXITCODE" }

    Write-Host "=== 2/6 javac ===" -ForegroundColor Cyan
    Write-Host "  sources: $($Sources.Count)"
    $Sources | ForEach-Object { Write-Host "    $(Split-Path $_ -Leaf)" }
    & "$javaHome\bin\javac.exe" `
        -source 8 -target 8 `
        -bootclasspath $androidJar `
        -encoding UTF-8 `
        -nowarn `
        -d "$work\classes" `
        "$work\generated\com\dsh\launcher\R.java" $Sources 2>&1 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { throw "javac failed: $LASTEXITCODE" }

    Write-Host "=== 3/6 d8 ===" -ForegroundColor Cyan
    New-Item -ItemType Directory -Path "$work\dex" -Force | Out-Null
    $classFiles = @(Get-ChildItem "$work\classes" -Recurse -Filter *.class | ForEach-Object { $_.FullName })
    Write-Host "  classes: $($classFiles.Count)"
    Push-Location "$work\classes"
    & "$javaHome\bin\jar.exe" cf "$work\classes.jar" .
    Pop-Location
    Write-Host "  jar: $((Get-Item "$work\classes.jar").Length) bytes"
    & "$bt\d8.bat" --lib $androidJar --min-api 26 --output "$work\dex" "$work\classes.jar" 2>&1 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { throw "d8 failed: $LASTEXITCODE" }
    Get-ChildItem "$work\dex" | ForEach-Object { Write-Host "  $($_.Name) $($_.Length) bytes" }

    Write-Host "=== 4/6 pack classes.dex ===" -ForegroundColor Cyan
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::Open("$work\base.apk", 'Update')
    $existing = $zip.Entries | Where-Object { $_.FullName -eq 'classes.dex' }
    if ($existing) { $existing.Delete() }
    [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $zip, "$work\dex\classes.dex", 'classes.dex', [System.IO.Compression.CompressionLevel]::Optimal)
    $zip.Dispose()
    Write-Host "  packed: $((Get-Item "$work\base.apk").Length) bytes"

    Write-Host "=== 5/6 zipalign ===" -ForegroundColor Cyan
    & "$bt\zipalign.exe" -f -p 4 "$work\base.apk" "$work\aligned.apk"
    if ($LASTEXITCODE -ne 0) { throw "zipalign failed: $LASTEXITCODE" }

    Write-Host "=== 6/6 sign ===" -ForegroundColor Cyan
    $ks = "$root\keystore\debug.keystore"
    if (-not (Test-Path $ks)) {
        New-Item -ItemType Directory -Path "$root\keystore" -Force | Out-Null
        & "$javaHome\bin\keytool.exe" -genkeypair `
            -keystore $ks `
            -alias androiddebugkey `
            -storepass android -keypass android `
            -keyalg RSA -keysize 2048 -validity 10000 `
            -dname "CN=Android Debug,O=Android,C=US" 2>&1 | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { throw "keytool failed: $LASTEXITCODE" }
    }
    $final = "$out\$Artifact"
    & "$bt\apksigner.bat" sign `
        --ks $ks `
        --ks-pass pass:android `
        --key-pass pass:android `
        --out $final `
        "$work\aligned.apk" 2>&1 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { throw "apksigner failed: $LASTEXITCODE" }

    & "$bt\apksigner.bat" verify --verbose $final 2>&1 | Select-String "Verified using v2|Verified using v3" | ForEach-Object { Write-Host "  $_" }

    $f = Get-Item $final
    Write-Host "OK: $($f.FullName)  $($f.Length) bytes" -ForegroundColor Green
}

if (-not (Test-Path $out)) { New-Item -ItemType Directory -Path $out -Force | Out-Null }
Remove-Item "$out\*.apk" -Force -ErrorAction SilentlyContinue

$src = @(
    "$apkDir\src\com\dsh\launcher\InstallerActivity.java",
    "$apkDir\src\com\dsh\launcher\Tasks2.java",
    "$apkDir\src\com\dsh\launcher\MainActivity.java",
    "$apkDir\src\com\dsh\launcher\Tasks.java",
    "$apkDir\src\com\dsh\launcher\WebActivity.java",
    "$apkDir\src\com\dsh\launcher\LauncherUi.java"
)

$vm = [regex]::Match((Get-Content "$apkDir\AndroidManifest.xml" -Raw), 'android:versionName="([^"]+)"')
$ver = if ($vm.Success) { $vm.Groups[1].Value } else { "0.0" }
Build-Apk -Name "dsh-android" -Manifest "$apkDir\AndroidManifest.xml" -Sources $src -AssetsDir "$root\installer\assets" -Artifact "DSH-$ver.apk"

Write-Host ""
Write-Host "=== 产物 ===" -ForegroundColor Yellow
Get-ChildItem "$out\*.apk" | ForEach-Object { Write-Host "  $($_.Name)  $($_.Length) bytes" }

function Build-Module {
    param(
        [string]$Source,
        [string]$Artifact
    )

    Write-Host ""
    Write-Host "########## module: $Artifact ##########" -ForegroundColor Magenta
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $final = "$out\$Artifact"
    if (Test-Path $final) { Remove-Item $final -Force }

    $srcRoot = (Resolve-Path $Source).Path.TrimEnd('\')
    $zip = [System.IO.Compression.ZipFile]::Open($final, 'Create')
    try {
        Get-ChildItem $srcRoot -Recurse -File | Sort-Object FullName | ForEach-Object {
            $rel = $_.FullName.Substring($srcRoot.Length + 1).Replace('\', '/')
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $zip, $_.FullName, $rel, [System.IO.Compression.CompressionLevel]::Optimal)
            Write-Host "  $rel  $($_.Length) bytes"
        }
    } finally {
        $zip.Dispose()
    }

    $f = Get-Item $final
    Write-Host "OK: $($f.FullName)  $($f.Length) bytes" -ForegroundColor Green
}

if (Test-Path "$root\module\module.prop") {
    Build-Module -Source "$root\module" -Artifact "DSH-System-$ver.zip"
}
