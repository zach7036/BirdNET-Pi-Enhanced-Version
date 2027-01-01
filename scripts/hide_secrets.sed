# What only the owner may know, left out of what the station shows of its logs (sed -E -f): the sign-in
# and path of a camera's address, a password in any other address (before its name, or after the ?, where
# some cameras want it), the station's BirdWeather code, and the hash of its own password (and the key to
# the Log page).
s#(rtsps?|rtmps?)://([^/ ]*@)?([^/ ,?]*)[^ ]*#\1://\3/...#g
s#://[^/ ?]*\?[^/ ]*@[^ ]*#://...#g
s#://[^/ ]*@#://#g
s#(://[^ "?]*)\?[^ "]*#\1?...#g
s#(GET|HEAD|POST|PUT) (/[^ ?]*)\?[^ ]*#\1 \2?...#g
s#(Authorization: ).*#\1(hidden)#g
s#/stations/[^/ ]+/#/stations/.../#g
s#\$(2[abxy]|argon2[a-z]*)\$[^ ]+#(hidden)#g
s#birdnet_log=[0-9a-f]+#birdnet_log=...#g
s#JDJ[A-Za-z0-9+/=]{40,}#(hidden)#g
