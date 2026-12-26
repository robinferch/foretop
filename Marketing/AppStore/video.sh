#!/bin/zsh
# Cuts the App Store videos from the recordings in footage/ (see README.md):
#   preview-iphone.mp4  886 × 1920   App preview, iPhone 6.9"
#   preview-ipad.mp4   1600 × 1200   App preview, iPad 13"
#   header.mp4         3840 × 1646   header of the product page, loops
#   search.mp4         3240 × 2160   search results, loops
#   header.png, universal.png        still pictures of the same scene
set -euo pipefail
cd "$(dirname "$0")"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
work=$(mktemp -d)

mark() { awk -v m=$2 '$1 == m { print $2 }' footage/$1.marks; }
# The simulator records the iPad upright or on its side, depending on how it was turned.
turn() { [[ $1 == *ipad* && $(ffmpeg -nostdin -i footage/$1.mov -frames:v 1 -f null - 2>&1 | grep -A9 "^Output" | grep -oE "[0-9]{4}x[0-9]{4}" | head -1) == 2064x* ]] && echo "transpose=2," || true; }
x264=(-c:v libx264 -preset slow -pix_fmt yuv420p -r 30 -color_primaries bt709 -color_trc bt709 -colorspace bt709 -movflags +faststart)
silence=(-f lavfi -i anullsrc=channel_layout=stereo:sample_rate=48000)

# preview <device> <language> <size> <mark offset length>…
preview() {
  local source=$1-$2 size=$3 file=footage/tour-$1-$2.mov filter="" n=0 inputs=() folder=$4 name=$1; shift 4
  local turned=$(turn tour-$source)
  for cut in "$@"; do
    local parts=(${=cut})
    local from=$(mark tour-$source $parts[1])
    # The recorder writes nothing while the screen stands still, so start early and hold the last picture.
    inputs+=(-ss $((from + parts[2] - 8)) -t $((parts[3] + 8)) -i $file)
    filter+="[$n]fps=30:start_time=0,tpad=stop_mode=clone:stop_duration=20,trim=start=8:duration=$parts[3],setpts=PTS-STARTPTS,${turned}scale=${size%x*}:${size#*x}:force_original_aspect_ratio=increase:flags=lanczos,crop=${size%x*}:${size#*x},setsar=1[v$n];"
    n=$((n + 1))
  done
  filter+="$(for i in {0..$((n - 1))}; do printf '[v%s]' $i; done)concat=n=${n}[v]"
  ffmpeg -nostdin -v error -y $inputs $silence -filter_complex $filter -map "[v]" -map ${n}:a -shortest $x264 -profile:v high -level 4.0 -b:v 11M -maxrate 12M -bufsize 16M -c:a aac -b:a 256k export/$folder/preview-$name.mp4
}

# scene <name> <language> <folder> <size> <level> <"device x y width height radius border outer">…
scene() {
  local name=$1 lang=$2 folder=$3 size=$4 level=$5; shift 5
  local length=15 fade=0.6
  local inputs=() n=0 screens=() filter="color=0x0b7a5c:s=${size}:r=30:d=$((length + fade))[s0];"
  for device in "$@"; do
    local d=(${=device})
    local source=header-$d[1]-$lang
    # The iPhone shows its one stream a little earlier than the iPad its six.
    local early=$([[ $d[1] == iphone ]] && echo -0.7 || echo 0.1)
    inputs+=(-ss $(($(mark $source stage) + early)) -t $((length + fade + 0.5)) -i footage/$source.mov)
    filter+="[$n]fps=30,$(turn $source)scale=${d[4]}:${d[5]}:flags=lanczos,setsar=1,tpad=stop_mode=clone:stop_duration=1,trim=duration=$((length + fade)),setpts=PTS-STARTPTS[d$n];[s$n][d$n]overlay=${d[2]}:${d[3]}[s$((n + 1))];"
    screens+=("$d[2],$d[3],$d[4],$d[5],$d[6],$d[7],$d[8]")
    n=$((n + 1))
  done
  "$CHROME" --headless=new --user-data-dir=$work/$name-$lang --hide-scrollbars --force-device-scale-factor=1 --force-color-profile=srgb --default-background-color=00000000 \
    --window-size=${size/x/,} --screenshot=$work/$name.png "file://$PWD/frames.html?size=$size&screens=${(j:;:)screens}" >/dev/null 2>&1
  # The end dissolves into the start, so the loop has no visible seam.
  filter+="[s$n][$n]overlay=0:0,format=yuv420p,split[a][b];[a]trim=start=$fade,setpts=PTS-STARTPTS[main];[b]trim=duration=$fade,setpts=PTS-STARTPTS[head];[main][head]xfade=transition=fade:duration=$fade:offset=$((length - fade))[v]"
  if [[ $level == still ]]; then
    ffmpeg -nostdin -v error -y $inputs -i $work/$name.png -filter_complex $filter -map "[v]" -ss 5 -frames:v 1 -pix_fmt rgb24 export/$folder/$name.png
  else
    ffmpeg -nostdin -v error -y $inputs -i $work/$name.png -filter_complex $filter -map "[v]" -an $x264 -profile:v high -level $level -b:v 20M -maxrate 24M -bufsize 32M export/$folder/$name.mp4
  fi
}

ipad="ipad 690 230 1920 1440 34 36 70"
iphone="iphone 2690 600 480 1043 66 11 77"
for lang folder in en en-US de de-DE; do
  mkdir -p export/$folder
  preview iphone $lang 886x1920 $folder "live 0 5.5" "camera 0 4.5" "review 0.6 7.5" "scrub 0 7.5" "search 0.1 4.5" &
  preview ipad $lang 1600x1200 $folder "live 0 5.5" "camera 0 4.5" "review 0.9 8" "scrub 0 7.5" "search 0 1.7" "search 8 2.6" &
  scene header $lang $folder 3840x1646 5.1 $ipad $iphone &
  wait
  scene search $lang $folder 3240x2160 5.1 "ipad 320 236 2600 1950 46 50 96" &
  mv export/$folder/header.png $work/ 2>/dev/null || true
  scene universal $lang $folder 5244x2950 still "ipad 942 420 2622 1967 46 50 96" "iphone 3674 925 656 1425 90 15 105" &
  wait
  ffmpeg -nostdin -v error -y -ss 5 -i export/$folder/header.mp4 -frames:v 1 -pix_fmt rgb24 export/$folder/header.png
done
