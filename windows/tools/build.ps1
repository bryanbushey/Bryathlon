# Makes dist\Bryathlon-Windows.zip on Windows. Run "npm install" first, then "npm run dist".
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
npx --no install-electron            # Electron 42 and later fetch the program separately from the npm package
$from = 'node_modules\electron\dist'
if (-not (Test-Path "$from\electron.exe")) { throw 'Electron is missing. Run "npm install" first.' }
$to = 'dist\Bryathlon'
if (Test-Path $to) { Remove-Item $to -Recurse -Force }
New-Item -ItemType Directory $to | Out-Null
Copy-Item "$from\*" $to -Recurse
Rename-Item "$to\electron.exe" 'Bryathlon.exe'
Remove-Item "$to\resources\default_app.asar" -ErrorAction SilentlyContinue
Get-ChildItem "$to\locales\*.pak" -Exclude 'en-US.pak' | Remove-Item
Copy-Item 'app' "$to\resources\app" -Recurse
Copy-Item 'READ-ME-FIRST.txt', 'CREDITS.txt' $to
# The program's own icon and name need Python 3; without it the app works the same with Electron's icon.
if (Get-Command python -ErrorAction SilentlyContinue) { python tools\brand.py "$to\Bryathlon.exe" 'app\img\icon.ico' }
Compress-Archive $to 'dist\Bryathlon-Windows.zip' -Force
Write-Host 'Made dist\Bryathlon-Windows.zip'
