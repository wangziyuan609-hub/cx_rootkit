$ErrorActionPreference='Continue'
$ROOT='D:\ScreenMind\FocusCloak'
$BT='D:\android-build\build-tools\android-14'
$JDK='D:\android-build\jdk\jdk-17.0.21+9\bin'
$AJAR='D:\android-build\platform\android-35\android.jar'
$XAPI='D:\ScreenMind\FocusCloak\libs\xposed-api-82.jar'
$BUILD=Join-Path $ROOT 'build'
if(Test-Path $BUILD){ Remove-Item $BUILD -Recurse -Force }
New-Item -ItemType Directory -Force -Path $BUILD,(Join-Path $BUILD 'classes'),(Join-Path $BUILD 'dex') | Out-Null
$env:PATH="$JDK;$BT;$env:PATH"
& "$BT\aapt2.exe" link -o (Join-Path $BUILD 'base.apk') -I $AJAR --manifest (Join-Path $ROOT 'AndroidManifest.xml') --java (Join-Path $BUILD 'gen') --min-sdk-version 26 --target-sdk-version 35 -A (Join-Path $ROOT 'assets') 2>&1 | Out-String
& "$JDK\javac.exe" -encoding UTF-8 -source 8 -target 8 -nowarn -classpath "$AJAR;$XAPI" -d (Join-Path $BUILD 'classes') (Join-Path $ROOT 'src\com\screenmind\focuscloak\FocusCloak.java') 2>&1 | Out-String
$classes=@(Get-ChildItem (Join-Path $BUILD 'classes') -Recurse -Filter *.class | ForEach-Object FullName)
& "$BT\d8.bat" --lib $AJAR --min-api 26 --output (Join-Path $BUILD 'dex') @classes 2>&1 | Select-Object -Last 3
Add-Type -AssemblyName System.IO.Compression.FileSystem
$apk=Join-Path $BUILD 'base.apk'
$zip=[System.IO.Compression.ZipFile]::Open($apk,'Update')
[System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,(Join-Path $BUILD 'dex\classes.dex'),'classes.dex') | Out-Null
$zip.Dispose()
& "$BT\zipalign.exe" -f -p 4 $apk (Join-Path $BUILD 'aligned.apk') 2>&1 | Out-String
$env:SCREENMIND_KS_PASS='screenmind-local'
& "$BT\apksigner.bat" sign --ks 'D:\ScreenMind\screenmind.keystore' --ks-pass env:SCREENMIND_KS_PASS --key-pass env:SCREENMIND_KS_PASS --out (Join-Path $ROOT 'FocusCloak.apk') (Join-Path $BUILD 'aligned.apk') 2>&1 | Select-Object -Last 2
if(Test-Path (Join-Path $ROOT 'FocusCloak.apk')){ "built " + (Get-Item (Join-Path $ROOT 'FocusCloak.apk')).Length + " bytes" }

