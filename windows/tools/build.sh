#!/bin/zsh
# Makes dist/Bryathlon-Windows.zip on a Mac: tools/build.sh path/to/electron-v45.8.2-win32-x64.zip
set -e
Z=${1:A}; cd "$(dirname "$0")/.."; T=dist/Bryathlon
rm -rf $T dist/Bryathlon-Windows.zip; mkdir -p $T; unzip -q $Z -d $T
mv $T/electron.exe $T/Bryathlon.exe; rm -f $T/resources/default_app.asar
find $T/locales -name '*.pak' ! -name 'en-US.pak' -delete      # Chromium's own menus in other languages; the app is in English
cp -R app $T/resources/app; find $T -name .DS_Store -delete
cp READ-ME-FIRST.txt CREDITS.txt $T/; perl -pi -e 's/\r?\n/\r\n/' $T/READ-ME-FIRST.txt $T/CREDITS.txt
python3 -I tools/brand.py $T/Bryathlon.exe app/img/icon.ico
cd dist; zip -q -r -X -9 Bryathlon-Windows.zip Bryathlon; ls -l Bryathlon-Windows.zip
