#!/usr/bin/env bash
source /etc/birdnet/birdnet.conf
if [ "${APPRISE_WEEKLY_REPORT}" == "1" ]; then
	REPORT_DATE=$(date -d '7 days ago' +%Y-%m-%d)
	NOTIFICATION=$(curl -fsS "http://localhost/views.php?view=Weekly%20Report&ascii=true&date=${REPORT_DATE}")
	if [ -n "${NOTIFICATION}" ]; then
		firstLine=$(printf '%s\n' "${NOTIFICATION}" | head -1)
		BODY=$(printf '%s\n' "${NOTIFICATION}" | tail -n +2)
		"$HOME/BirdNET-Pi/birdnet/bin/apprise" -vv -t "${firstLine}" -b "${BODY}" --input-format=text --config="$HOME/BirdNET-Pi/apprise.txt"
	fi
fi
