mkdir -p .build
flags=(-target arm64-apple-macosx14.0 -module-cache-path "$PWD/.build/cache2")
# Some Command Line Tools installations contain duplicate SwiftBridging maps.
include="$(xcode-select -p)/usr/include/swift"
if [[ -f "$include/bridging.modulemap" && -f "$include/module.modulemap" ]] &&
   cmp -s <(grep -v "^//" "$include/bridging.modulemap") <(grep -v "^//" "$include/module.modulemap"); then
    touch .build/empty
    echo "{'version':0,'roots':[{'type':'file','name':'$include/module.modulemap','external-contents':'$PWD/.build/empty'}]}" > .build/overlay.yaml
    flags+=(-vfsoverlay "$PWD/.build/overlay.yaml")
fi
core=()
for file in Sources/StudyFlow/*.swift; do
    [[ "$file" == */App.swift ]] || core+=("$file")
done
