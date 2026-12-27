#!/bin/bash
apt-get -s purge cinnamon cinnamon-common cinnamon-session cinnamon-settings-daemon cinnamon-control-center muffin muffin-common mint-meta-cinnamon 2>&1 | grep -E '^(Remv|E:|W:)' | awk '{print $1, $2}'
