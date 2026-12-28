#!/bin/sh
# Runs the C core's tests (Packages/DelosKit/Sources/CDelosXbox/core/tests) on this Mac, under the address and undefined-behaviour
# sanitizers: rtp_test (packets, picture sizes, RTCP), input_test (controller packets and their timing), media_test (whole pictures, loss)
# and loop_test (the transport against a second peer over 127.0.0.1, about 40 s). loop_test links the libraries as the package builds them.
#
#   sh tools/xbox/test-transport.sh [quick]          quick: without loop_test
set -eu
cd "$(dirname "$0")/../../Packages/DelosKit"
src=Sources/CDelosXbox/core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
flags="-g -O1 -Wall -Wextra -fsanitize=address,undefined -fno-sanitize-recover=undefined"

cc -std=c11 $flags "$src/xs_rtp.c" "$src/tests/rtp_test.c" -o "$work/rtp_test"
"$work/rtp_test"
cc -std=c11 $flags "$src/xs_input.c" "$src/tests/input_test.c" -o "$work/input_test"
"$work/input_test"
cc -std=c11 $flags "$src/xs_rtp.c" "$src/xs_h264.c" "$src/xs_rate.c" "$src/tests/media_test.c" -o "$work/media_test"
"$work/media_test"
[ "${1:-}" != quick ] || exit 0

DELOS_XBOX=1 swift build --target CDelosXbox >"$work/build.log" 2>&1 || { tail -n 40 "$work/build.log" >&2; exit 1; }
products=$(swift build --show-bin-path)
for unit in xs_rtp xs_input xs_h264 xs_rate; do cc -std=c11 $flags -c "$src/$unit.c" -o "$work/$unit.o"; done
c++ -std=c++17 $flags -DRTC_STATIC -DRTC_ENABLE_WEBSOCKET=0 -DRTC_ENABLE_MEDIA=1 -ISources/CDataChannel/libdatachannel/include \
    "$src/xs_transport_ldc.cpp" "$src/tests/loop_test.cpp" "$work/xs_rtp.o" "$work/xs_input.o" "$work/xs_h264.o" "$work/xs_rate.o" \
    "$products/CDataChannel.o" "$products/CJuice.o" "$products/CSrtp.o" "$products/CUsrsctp.o" \
    -F "$products" -framework OpenSSL -Wl,-rpath,"$products" -o "$work/loop_test"
"$work/loop_test"
