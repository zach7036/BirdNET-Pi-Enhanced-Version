#!/usr/bin/env bash

if [ "$EUID" == 0 ]
  then echo "Please run as a non-root user."
  exit 1
fi

if [ "$(uname -m)" != "aarch64" ] && [ "$(uname -m)" != "x86_64" ];then
  echo "BirdNET-Pi requires a 64-bit OS.
It looks like your operating system is using $(uname -m),
but would need to be aarch64."
  exit 1
fi

PY_VERSION=$(python3 -c "import sys; print(f'{sys.version_info[0]}{sys.version_info[1]}')")
if [ "${PY_VERSION}" == "39" ] ;then
  echo "### BirdNET-Pi requires a newer OS. Bullseye is deprecated, please use Bookworm. ###"
  [ -z "${FORCE_BULLSEYE}" ] && exit 1
fi

# we require passwordless sudo
sudo -K
if ! sudo -n true 2>/dev/null; then
    echo "### Nothing was installed yet: this system asks for a password before admin commands (sudo). ###"
    echo "The installer, and later the station itself, need those commands without a password."
    if which raspi-config &> /dev/null; then
        # Raspberry Pi OS asks for one on every new card since April 2026
        echo "To turn that password off, run this once. It asks for the password you log in with:"
        echo ""
        echo "    sudo raspi-config nonint do_sudo_pass 1"
        echo ""
        echo "(Or run: sudo raspi-config, then choose System Options, Admin Password, and answer No.)"
    else
        echo "Allow $(id -un) to use sudo without a password."
    fi
    echo "Then start this installer again."
    exit 1
fi

# Simple new installer
HOME=$HOME
USER=$USER

export HOME=$HOME
export USER=$USER

PACKAGES_MISSING=
for cmd in git jq ; do
  if ! which $cmd &> /dev/null;then
      PACKAGES_MISSING="${PACKAGES_MISSING} $cmd"
  fi
done
if [[ ! -z $PACKAGES_MISSING ]] ; then
  sudo apt update
  sudo apt -y install $PACKAGES_MISSING
fi

branch=main
git clone -b $branch --depth=1 https://github.com/zach7036/BirdNET-Pi-Enhanced-Version.git ${HOME}/BirdNET-Pi &&

$HOME/BirdNET-Pi/scripts/install_birdnet.sh
if [ ${PIPESTATUS[0]} -eq 0 ];then
  echo "Installation completed successfully"
  sudo reboot
else
  echo "The installation exited unsuccessfully."
  exit 1
fi
