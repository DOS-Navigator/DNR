#!/bin/sh
# apt.sh PACKAGE...: installs them. A server that stops answering has kept a job waiting for an hour and
# more, so each try has a limit, and there are three.
S=$(command -v sudo)
export DEBIAN_FRONTEND=noninteractive
O="-qq -o Acquire::Retries=3 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 -o DPkg::Lock::Timeout=60"
for try in 1 2 3; do
  if timeout -k 20 300 $S apt-get $O update && timeout -k 20 900 $S apt-get $O install -y "$@"; then exit 0; fi
  echo "Try $try to install $* did not work" >&2
  $S dpkg --configure -a
  sleep 15
done
exit 1