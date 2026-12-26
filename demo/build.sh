#!/bin/sh
# Turns the sample scenes into everything the demo server plays. Needs ffmpeg and node.
# Scenes: Mixkit Stock Video Free License, https://mixkit.co/license/#videoFree
set -eu
cd "$(dirname "$0")"
work=.work media=public/media
mkdir -p $work $media/hls $media/events $media/preview $media/frames data/live
ff() { ffmpeg -v error -nostdin -y "$@"; }
h264="-c:v libx264 -preset medium -profile:v high -pix_fmt yuv420p -g 25 -keyint_min 25 -sc_threshold 0 -bf 0"

# scene <name> <mixkit id> <seconds used> <event seconds> <how to empty the picture>
scene() {
  name=$1 id=$2 used=$3 event=$4 patch=$5
  [ -s "$work/$name.src.mp4" ] || curl -fsSL -o "$work/$name.src.mp4" "https://assets.mixkit.co/videos/$id/$id-720.mp4"
  ff -ss "$used" -i "$work/$name.src.mp4" -filter_complex "$patch" -frames:v 1 "$work/$name.empty.png"
  # The visit ends in the empty view, which then stays for 30 seconds. A little grain keeps it alive.
  ff -t "$used" -i "$work/$name.src.mp4" -loop 1 -framerate 25 -t 60 -i "$work/$name.empty.png" -filter_complex \
    "[0]fps=25,format=yuv420p,settb=AVTB[a];[1]format=yuv420p,settb=AVTB[b];[a][b]xfade=duration=0.4:offset=$(echo "$used" | awk '{print $1-0.44}'),noise=alls=4:allf=t,trim=duration=$((event + 30))" \
    $h264 -crf 23 "$work/$name.mp4"
  finish "$name" "$event"
}

finish() {
  name=$1 event=$2
  ff -i "$work/$name.mp4" -c copy -movflags frag_keyframe+empty_moov+default_base_moof+cmaf "$media/hls/$name.mp4"
  ff -i "$work/$name.mp4" -c copy -movflags frag_every_frame+empty_moov+default_base_moof "data/live/$name.mp4"
  mkdir -p "$media/frames/$name"
  ff -ss "$event" -i "$work/$name.mp4" -frames:v 1 -q:v 3 "$media/frames/$name/quiet.jpg"
  ff -loop 1 -framerate 1 -t 3600 -i "$media/frames/$name/quiet.jpg" -vf scale=426:240 -c:v libx264 -preset veryfast -tune stillimage -crf 30 -g 60 -pix_fmt yuv420p -movflags +faststart "$media/preview/$name-quiet.mp4"
  [ "$event" = 0 ] && return
  ff -t "$event" -i "$work/$name.mp4" -vf fps=1 -q:v 3 -start_number 0 "$media/frames/$name/%d.jpg"
  ff -t "$event" -i "$work/$name.mp4" -c copy -movflags +faststart "$media/events/$name.mp4"
  ff -t "$event" -i "$work/$name.mp4" -vf scale=426:240 -r 8 -c:v libx264 -crf 26 -g 8 -pix_fmt yuv420p -movflags +faststart "$media/preview/$name.mp4"
  ff -t "$event" -i "$work/$name.mp4" -vf "fps=4,setpts=PTS/2,scale=320:-2:flags=lanczos,split[a][b];[a]palettegen=96[p];[b][p]paletteuse" "$media/events/$name.gif"
}

# Covers the visitor with a mirrored piece of the same picture: width, taken from, fade, placed at.
fill() { echo "[0]crop=$1:720:$2:0,hflip,format=rgba,geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='$3'[p];[0][p]overlay=$4:0"; }

scene path 31136 10.5 11 null
scene door 31155 8.88 9 "$(fill 330 330 '255*clip((W-X)/60,0,1)' 0)"
scene gate 31297 9.16 10 "$(fill 580 60 '255*clip(X/120,0,1)' 700)"
scene garden 33152 21.4 22 "$(fill 380 0 '255*clip(X/40,0,1)*clip((W-X)/60,0,1)' 360)"

# Nobody visits the pool. It plays forwards and backwards.
[ -s $work/pool.src.mp4 ] || curl -fsSL -o $work/pool.src.mp4 https://assets.mixkit.co/videos/47286/47286-720.mp4
ff -t 15 -i $work/pool.src.mp4 -filter_complex "[0]fps=25,split[a][b];[b]reverse[r];[a][r]concat,trim=duration=30" $h264 -crf 24 $work/pool.mp4
finish pool 0

# Square pictures for lists: <name> <second> <left edge>
mkdir -p $media/thumbnails
square() { ff -i "$media/frames/$1/$2.jpg" -vf "crop=700:700:$3:10,scale=360:360" -q:v 3 "$media/thumbnails/$1-$2.jpg"; }
square path 2 270; square path 4 200; square path 5 170; square path 7 300
square door 3 60; square door 5 80; square door 6 160; square door 7 160
square gate 2 560; square gate 4 480; square gate 6 60; square gate 7 340
square garden 2 200; square garden 7 200; square garden 12 200; square garden 18 200

# Birdseye: all cameras in one picture, in the format Frigate uses for it.
ff -i $work/path.mp4 -i $work/door.mp4 -i $work/gate.mp4 -i $work/garden.mp4 -i $work/pool.mp4 -filter_complex \
  "[0]scale=426:240[a];[1]scale=426:240[b];[2]scale=426:240[c];[3]scale=640:360[d];[4]scale=640:360[e];[a][b][c]hstack=3,pad=1280:240:1:0[t];[d][e]hstack[u];[t][u]vstack,pad=1280:720:0:60" \
  -t 30 -c:v mpeg1video -b:v 1800k -r 25 -g 25 -bf 0 -f mpegts data/live/birdseye.ts

node index.mjs
du -sh public data
