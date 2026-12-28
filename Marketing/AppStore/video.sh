#!/bin/zsh
# Makes the App Store videos from the recordings in footage/ (see README.md):
#   preview-iphone.mp4  886 × 1920   App preview, iPhone 6.9"
#   preview-ipad.mp4   1600 × 1200   App preview, iPad 13"
#   header.mp4         3840 × 1646   header of the product page, loops
#   search.mp4         3240 × 2160   search results, loops
#   header.png, universal.png        still pictures from the same film
set -euo pipefail
cd "$(dirname "$0")"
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

# The header film is made with Remotion in video/. It gets the courier's scene in 4K, and the recordings of both
# devices as plain 30 fps clips that start with the visit.
clip() { # <phone|pad> <iphone|ipad> <language>
  local source=header-$2-$3 size=$([[ $1 == pad ]] && echo 2752:2064 || echo 1320:2868)
  ffmpeg -nostdin -v error -y -ss $(mark $source stage) -t 17 -i footage/$source.mov -vf "fps=30,$(turn $source)scale=$size" -an -c:v libx264 -preset fast -crf 14 -g 15 -pix_fmt yuv420p video/public/$1-$3.mp4
}
# Finds the second of a recording that shows the scene's fifth second, and says how far they are apart.
offset() { # <phone|pad> <language> <crop of the camera's picture>
  ffmpeg -nostdin -v info -ss 1 -i video/public/$1-$2.mp4 -i $work/fifth.png -lavfi "[0]crop=$3,scale=320:180,format=gray[a];[1]loop=-1:1,format=gray[b];[a][b]psnr=shortest=1:stats_file=$work/$1-$2.txt" -f null - 2>/dev/null
  awk '{ sub(".*psnr_avg:", ""); if ($1 > best) { best = $1; at = NR - 1 } } END { printf "%.3f", 1 + at / 30 - 5 }' $work/$1-$2.txt
}
film() { # <composition> <language> <folder> <offsets>
  (cd video && npx remotion render src/index.jsx $1 $work/$1-$2.mp4 --props="$4" --codec=h264 --crf=1 --muted --color-space=bt709 --concurrency=${CORES:-5} --log=error)
  ffmpeg -nostdin -v error -y -i $work/$1-$2.mp4 -an $x264 -profile:v high -level 5.1 -b:v 20M -maxrate 24M -bufsize 32M export/$3/$1.mp4
}
still() { # <composition> <language> <folder> <offsets> <file name>
  (cd video && npx remotion still src/index.jsx $1 $work/$5-$2.png --props="$4" --frame=${STILL:-360} --log=error)
  ffmpeg -nostdin -v error -y -i $work/$5-$2.png -pix_fmt rgb24 export/$3/$5.png
}

[[ -d video/node_modules ]] || (cd video && npm ci)
mkdir -p video/public export/{en-US,de-DE}
cp ../../assets/icon.svg assets/art/cat.png video/public/
[[ -s footage/courier.mp4 ]] || curl -fsSL -o footage/courier.mp4 https://assets.mixkit.co/videos/31136/31136-2160.mp4
ffmpeg -nostdin -v error -y -i footage/courier.mp4 -an -r 30 -c:v libx264 -preset fast -crf 14 -g 15 -pix_fmt yuv420p video/public/courier.mp4
ffmpeg -nostdin -v error -y -ss 5 -i footage/courier.mp4 -frames:v 1 -vf scale=320:180 $work/fifth.png

for lang folder in en en-US de de-DE; do
  preview iphone $lang 886x1920 $folder "live 0 5.5" "camera 0 4.5" "review 0.6 7.5" "scrub 0 7.5" "search 0.1 4.5" &
  preview ipad $lang 1600x1200 $folder "live 0 5.5" "camera 0 4.5" "review 0.9 8" "scrub 0 7.5" "search 0 1.7" "search 8 2.6" &
  clip phone iphone $lang & clip pad ipad $lang & wait
  offsets="{\"language\":\"$lang\",\"offsets\":{\"phone\":$(offset phone $lang 1320:742:0:348),\"pad\":$(offset pad $lang 880:495:936:748)}}"
  echo $offsets
  film header $lang $folder $offsets
  film search $lang $folder $offsets
  still header $lang $folder $offsets header
  still universal $lang $folder $offsets universal
done
