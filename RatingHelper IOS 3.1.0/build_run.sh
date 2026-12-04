#!/bin/bash
set -u
cd "/home/van/rh_rollback_build/RatingHelper IOS" || exit 2
flock /tmp/xtool.lock xtool dev build 2>&1 | tee build.log
echo "BUILD_DONE rc=${PIPESTATUS[0]}" >> build.log
