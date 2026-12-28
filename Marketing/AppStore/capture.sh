#!/bin/zsh
# Takes the App Store pictures and recordings in the simulator: ./capture.sh [en|de] [iphone|ipad]
# Needs `npm start` in demo/ and two simulators, an iPhone with a 6.9" display and an iPad with 13":
#   IPHONE=<udid> IPAD=<udid> ./capture.sh
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD/../.. work=$(mktemp -d) url=${DEMO_URL:-http://127.0.0.1:15200}
languages=(${=1:-en de}) devices=(${=2:-iphone ipad})
: ${IPHONE:?} ${IPAD:?}
mkdir -p footage assets/screens/{en,de}

# A recorder left behind would block the next one.
trap 'pkill -INT -P $$ -f recordVideo || true' EXIT
now() { perl -MTime::HiRes=time -e 'printf "%.2f", time' }
# A zone in which it's about nine in the morning, so the times in the pictures suit the clock.
hour=$((10#$(date -u +%H))) away=$((hour - 9))
export TEST_RUNNER_STORE_URL=$url TEST_RUNNER_STORE_TIMEZONE=$( ((away > 12)) && echo "Etc/GMT-$((24 - away))" || { ((away >= 0)) && echo "Etc/GMT+$away" || echo "Etc/GMT$away" } )

test_run() { # <udid> <test> <result name>
  xcodebuild test-without-building -project $root/Foretop.xcodeproj -scheme Foretop -destination "platform=iOS Simulator,id=$1" -derivedDataPath $work/build \
    -parallel-testing-enabled NO -collect-test-diagnostics never -only-testing:ForetopUITests/StoreTests/$2 -resultBundlePath $work/$3.xcresult > $work/$3.log 2>&1 || { grep error: $work/$3.log; exit 1 }
}

record() { # <udid> <test> <name>: a recording and the seconds at which things happen in it
  xcrun simctl io $1 recordVideo --codec h264 --force footage/$3.mov 2> $work/$3.err & local recorder=$!
  until grep -q "Recording started" $work/$3.err; do kill -0 $recorder; sleep 0.05; done
  local start=$(now)
  test_run $1 $2 $3
  kill -INT $recorder; wait $recorder || true
  awk -v start=$start '/^MARK/ { printf "%s %.2f\n", $2, $3 - start }' $work/$3.log > footage/$3.marks
  echo $start > $work/$3.start
}

xcodebuild build-for-testing -quiet -project $root/Foretop.xcodeproj -scheme Foretop -destination "platform=iOS Simulator,id=$IPHONE" -derivedDataPath $work/build
for lang in $languages; do
  export TEST_RUNNER_STORE_LANGUAGE=$lang
  # The date in the iPad's status bar follows the system's language.
  region=$([[ $lang == de ]] && echo de_DE || echo en_US)
  if [[ $(xcrun simctl spawn $IPAD defaults read -g AppleLocale 2>/dev/null) != $region ]]; then
    xcrun simctl spawn $IPAD defaults write -g AppleLanguages -array ${region/_/-}
    xcrun simctl spawn $IPAD defaults write -g AppleLocale $region
    xcrun simctl shutdown $IPAD; xcrun simctl boot $IPAD; xcrun simctl bootstatus $IPAD >/dev/null; sleep 5
  fi
  for device in $devices; do
    udid=$([[ $device == ipad ]] && echo $IPAD || echo $IPHONE)
    xcrun simctl status_bar $udid override --time 9:41 --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4
    for test in testPictures testProxy; do
      test_run $udid $test $device-$lang-$test
      xcrun xcresulttool export attachments --path $work/$device-$lang-$test.xcresult --output-path $work/$device-$lang-$test >/dev/null
      jq -r '.[].attachments[] | "\(.exportedFileName) \(.suggestedHumanReadableName)"' $work/$device-$lang-$test/manifest.json | while read -r file name; do
        [[ $name =~ '^([a-z]+)_[0-9]+_.*png$' ]] || continue
        # Pictures come out upright although the device is held sideways.
        ffmpeg -nostdin -v error -y -i $work/$device-$lang-$test/$file $([[ $device == ipad || $match[1] == full ]] && echo -vf transpose=2) -q:v 2 assets/screens/$lang/$device-$match[1].jpg
      done
    done
    record $udid testTour tour-$device-$lang
  done
  [[ $#devices == 2 ]] || continue
  # Both devices watch the same visit, for the header.
  curl -fs "$url/stage?clear&path=-1500&door=-1483&gate=-1420" >/dev/null
  record $IPHONE testHeader header-iphone-$lang & one=$!
  record $IPAD testHeader header-ipad-$lang & two=$!
  until grep -q "^MARK ready" $work/header-iphone-$lang.log 2>/dev/null && grep -q "^MARK ready" $work/header-ipad-$lang.log 2>/dev/null; do sleep 0.3; done
  sleep 3
  staged=$(now); curl -fs "$url/stage?path=2&garden=-2" >/dev/null
  wait $one $two
  for device in iphone ipad; do printf "stage %.2f\n" $((staged - $(cat $work/header-$device-$lang.start))) >> footage/header-$device-$lang.marks; done
done
