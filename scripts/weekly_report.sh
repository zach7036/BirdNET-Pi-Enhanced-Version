#!/usr/bin/env bash
# Sends the report of the week that has just ended (Sunday to Saturday) to the station's Apprise
# services. Cron runs it early on Monday: templates/weekly_report.cron.
source /etc/birdnet/birdnet.conf
if [ "${APPRISE_WEEKLY_REPORT}" == 1 ]; then
	day=$(date -d '7 days ago' +%Y-%m-%d)
	# When the report can't be read (-f: an error page is no report), nothing is sent.
	if report=$(curl -fsS "http://localhost/views.php?view=Weekly%20Report&ascii=true&date=${day}") && [ -n "${report}" ]; then
		title=${report%%$'\n'*}
		body=${report#*$'\n'}
		"$HOME/BirdNET-Pi/birdnet/bin/apprise" -vv -t "${title}" -b "${body}" --input-format=text --config="$HOME/BirdNET-Pi/apprise.txt"
	fi
fi
