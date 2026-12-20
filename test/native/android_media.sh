#!/bin/bash
# Makes videos and pictures of several kinds, lets the app on the running Android
# emulator fit them for uploading, and checks what it made of them.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d)
ff() { ffmpeg -v error -y "$@"; }
sound=(-f lavfi -i "sine=440:d=10")
ff -f lavfi -i "testsrc2=s=1920x1080:r=15:d=10,noise=alls=12:allf=t" "${sound[@]}" -c:v libx264 -preset veryfast -b:v 6M -pix_fmt yuv420p -c:a aac "$dir/big.mp4"
ff -display_rotation:v:0 90 -i "$dir/big.mp4" -c copy "$dir/turned.mp4"
ff -f lavfi -i "testsrc2=s=640x360:r=15:d=5" -f lavfi -i "sine=440:d=5" -c:v libx264 -pix_fmt yuv420p -c:a aac "$dir/fine.mp4"
ff -i "$dir/fine.mp4" -c copy "$dir/box.mkv"
ff -i "$dir/fine.mp4" -c:v libx265 -tag:v hvc1 -c:a copy "$dir/hevc.mp4"
ff -i "$dir/fine.mp4" -c:v libvpx-vp9 -c:a libopus "$dir/fine.webm"
ff -i "$dir/fine.mp4" -c:v mpeg4 -vtag xvid -c:a libmp3lame "$dir/old.avi"
ff -f lavfi -i "testsrc2=s=5000x3000,noise=alls=40" -frames:v 1 -q:v 2 "$dir/photo.jpg"
cat > "$dir/list" << 'END'
big.mp4 4000000
turned.mp4 1500000
fine.mp4 4000000
box.mkv 4000000
hevc.mp4 4000000
fine.webm 4000000
old.avi 4000000
photo.jpg 1000000
END
ls -l "$dir"

python3 "$here/serve.py" "$dir" 2> "$dir/served.log" &
server=$!
adb reverse tcp:8099 tcp:8099
log=$(mktemp)
flutter run --debug -d "${1:-emulator-5554}" -t test/native/fit_main.dart > "$log" 2>&1 < <(sleep 1800) &
run=$!
trap 'kill $run $server 2> /dev/null || true' EXIT
for _ in $(seq 850); do
  grep -q 'FIT DONE' "$log" && break
  kill -0 $run 2> /dev/null || break
  sleep 2
done
grep -v 'libprotobuf' "$log" | tail -150
echo ---

bad=0
check() { # check <name> <most bytes> <codec> <longest side> <shape>
  local f="$dir/$1.out" size codec w h
  if [ ! -s "$f" ]; then echo "BAD $1: nothing came back"; bad=1; return; fi
  size=$(stat -c %s "$f")
  IFS=, read -r codec w h < <(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,width,height -of csv=p=0 "$f")
  local audio seconds turned
  audio=$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 "$f")
  seconds=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f")
  turned=$(ffprobe -v error -select_streams v:0 -show_entries stream_side_data=rotation -of csv=p=0 "$f" | tr -dc 0-9)
  if [ "${turned:-0}" = 90 ] || [ "${turned:-0}" = 270 ]; then local t=$w; w=$h; h=$t; fi
  local verdict=GOOD
  [ "$size" -le "$2" ] && [ "$codec" = "$3" ] && [ $((w > h ? w : h)) -le "$4" ] || verdict=BAD
  if [ "$5" = tall ]; then [ "$h" -gt "$w" ] || verdict=BAD; else [ "$w" -gt "$h" ] || verdict=BAD; fi
  [ "$3" = mjpeg ] || [ "$audio" = aac ] || verdict=BAD
  [ $verdict = GOOD ] || bad=1
  echo "$verdict $1: $size bytes, $codec ${w}x$h, sound ${audio:-none}, $seconds s"
}
check big.mp4 4000000 h264 1920 wide
check turned.mp4 1500000 h264 1280 tall
check box.mkv 4000000 h264 640 wide
check hevc.mp4 4000000 h264 640 wide
check old.avi 4000000 h264 640 wide
check photo.jpg 1000000 mjpeg 4096 wide
for same in fine.mp4 fine.webm; do
  if grep -q "FIT $same: as it is" "$log"; then echo "GOOD $same: left as it is"; else echo "BAD $same: was changed, or never reached"; bad=1; fi
done
grep -q 'FIT DONE' "$log" || bad=1
exit $bad
