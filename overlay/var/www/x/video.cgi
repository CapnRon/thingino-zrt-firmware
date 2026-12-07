#!/bin/sh
# video.cgi -- serve a recorded clip to the timeline player.
#
#   GET /x/video.cgi?path=/mnt/mmcblk0p1/raptor/<date>/<hh>/<file>.mp4
#
# Only files under the raptor roots are served; reads are public like
# timeline.cgi (the WebUI session is not required to scrub recordings).
# Supports a single byte range so the player can seek within a segment.

. /var/www/x/auth.sh
[ "${REQUEST_METHOD:-GET}" = "POST" ] && require_auth

deny() {
	printf 'Status: %s\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\n\r\n%s\n' "$1" "$2"
	exit 0
}

path=""
qs=${QUERY_STRING:-}
case "$qs" in
	*path=*) path=${qs#*path=} ;;
esac
path=${path%%&*}
path=$(printf '%s' "$path" | sed -e 's/%2[Ff]/\//g' -e 's/%20/ /g')

case "$path" in
	/*) ;;
	*) deny 400 "bad path" ;;
esac
case "$path" in
	*..*) deny 403 "forbidden" ;;
esac
case "$path" in
	/dev/shm/raptor/*|/mnt/mmcblk0p1/raptor/*) ;;
	*) deny 403 "forbidden" ;;
esac

real=$(readlink -f "$path" 2>/dev/null)
case "$real" in
	/dev/shm/raptor/*|/mnt/mmcblk0p1/raptor/*) path=$real ;;
	*) deny 403 "forbidden" ;;
esac
[ -f "$path" ] || deny 404 "not found"

size=$(stat -c %s "$path" 2>/dev/null)
case "$size" in ''|*[!0-9]*) deny 404 "not found" ;; esac
[ "$size" -gt 0 ] || deny 404 "empty"

start=0
end=$((size - 1))
partial=0
range=${HTTP_RANGE:-}
case "$range" in
	bytes=*)
		r=${range#bytes=}
		a=${r%%-*}
		b=${r#*-}
		b=${b%%,*}
		case "$a$b" in
			*[!0-9]*) ;;
			*)
				if [ -z "$a" ] && [ -n "$b" ]; then
					# suffix range: last N bytes
					[ "$b" -gt 0 ] || deny 416 "range"
					start=$((size - b))
					[ "$start" -lt 0 ] && start=0
				else
					start=$a
					[ -n "$b" ] && [ "$b" -lt "$end" ] && end=$b
				fi
				[ "$start" -ge "$size" ] && deny 416 "range"
				partial=1
				;;
		esac
		;;
esac

len=$((end - start + 1))

if [ "$partial" = 1 ]; then
	printf 'Status: 206 Partial Content\r\n'
	printf 'Content-Range: bytes %s-%s/%s\r\n' "$start" "$end" "$size"
else
	printf 'Status: 200 OK\r\n'
fi
printf 'Content-Type: video/mp4\r\n'
printf 'Accept-Ranges: bytes\r\n'
printf 'Content-Length: %s\r\n' "$len"
printf 'Cache-Control: no-store\r\n'
printf 'Connection: close\r\n'
printf '\r\n'

if [ "$partial" = 1 ]; then
	tail -c +$((start + 1)) "$path" 2>/dev/null | head -c "$len"
else
	cat "$path"
fi
exit 0
