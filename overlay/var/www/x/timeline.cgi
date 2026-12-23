#!/bin/sh

. /var/www/x/auth.sh
[ "${REQUEST_METHOD:-GET}" = "POST" ] && require_auth

# Clips are named in the camera clock (UTC here). No stored offset means the
# viewer's browser decides; the +8 default was showing clips hours "ahead".
TZ_FILE=/data/root/etc/clock/timezone
TZ_SET=0
OFFSET=0
if [ -r "$TZ_FILE" ]; then
	OFFSET=$(cat "$TZ_FILE" 2>/dev/null)
	case "$OFFSET" in
		''|*[!0-9-]*) OFFSET=0 ;;
		*) TZ_SET=1 ;;
	esac
fi

if [ "$REQUEST_METHOD" = "POST" ]; then
	tz="${QUERY_STRING#*tz=}"
	tz="${tz%%&*}"
	case "$tz" in
		''|*[!0-9-]*) ;;
		*)
			if [ "$tz" -ge -50400 ] && [ "$tz" -le 50400 ]; then
				mkdir -p /data/root/etc/clock
				printf '%s\n' "$tz" > "$TZ_FILE"
				OFFSET="$tz"
				TZ_SET=1
			fi
			;;
	esac
fi

# The list is ~115 bytes per clip (126 KB for a full card) and the Wi-Fi
# link is slow: gzip cuts it ~10x for 0.05 s of CPU.
GZIP=0
case "${HTTP_ACCEPT_ENCODING:-}" in
	*gzip*) command -v gzip >/dev/null 2>&1 && GZIP=1 ;;
esac

printf 'Content-Type: application/json\r\n'
[ "$GZIP" = 1 ] && printf 'Content-Encoding: gzip\r\nVary: Accept-Encoding\r\n'
printf 'Cache-Control: no-store\r\n'
printf 'Pragma: no-cache\r\n'
printf 'Connection: close\r\n'
printf '\r\n'

# One find, one sort, one awk: no per-file fork, no per-file stat.
# rmr layout: raptor/<YYYY-MM-DD>/<HH>/<HH-MM-SS>[.N].mp4 (the file name is
# the segment start time). Undated (1970-01-01) clips are repaired by
# clockfix after the MCU/NTP clock step and are left out until then.
# The awk uses substr checks instead of regexes: busybox awk spent ~0.45 s
# on the regex/gsub version for 1100 clips.
body() {
	printf '{"offset":%s,"tz_set":%s,"segments":[' "$OFFSET" "$TZ_SET"
	find /dev/shm/raptor /mnt/mmcblk0p1/raptor -type f -name '*.mp4' -exec stat -c '%n|%s' {} + 2>/dev/null |
		LC_ALL=C sort |
		awk -F '|' '
		{
			file = $1
			n = split(file, p, "/")
			day = p[n-2]
			if (length(day) != 10 || substr(day, 5, 1) != "-" || substr(day, 8, 1) != "-" || day == "1970-01-01") next
			time = substr(p[n], 1, 8)
			if (substr(time, 3, 1) != "-" || substr(time, 6, 1) != "-") next
			# rmr never writes quotes or backslashes; skip rather than escape.
			if (index(file, "\"") || index(file, "\\")) next
			printf "%s{\"path\":\"%s\",\"date\":\"%s\",\"time\":\"%s\",\"size\":%s}", sep, file, day, time, $2
			sep = ","
		}
		'
	printf ']}\n'
}

# The list only changes when rmr creates, renames (clockfix) or deletes a
# clip, and each of those changes its directory's mtime. Cache the answer
# under a key of all directory mtimes (0.06 s) instead of rebuilding it
# (0.5-0.9 s) on every request. Only the growing clip's size goes stale.
CACHE=/run/timeline-cgi
key=$( {
	echo "$OFFSET $TZ_SET $GZIP"
	find /dev/shm/raptor /mnt/mmcblk0p1/raptor -type d -exec stat -c '%n %Y' {} + 2>/dev/null
} | md5sum)
key=${key%% *}
if [ -n "$key" ] && [ -s "$CACHE/$key" ]; then
	cat "$CACHE/$key"
	exit 0
fi

mkdir -p "$CACHE"
tmp="$CACHE/.tmp.$$"
if [ "$GZIP" = 1 ]; then
	body | gzip -1 -c > "$tmp"
else
	body > "$tmp"
fi
cat "$tmp"
if [ -n "$key" ] && [ -s "$tmp" ]; then
	rm -f "$CACHE"/[0-9a-f]*
	mv -f "$tmp" "$CACHE/$key"
else
	rm -f "$tmp"
fi
exit 0
