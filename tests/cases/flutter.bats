#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

load ./kernel-helper.sh
load ./general-helper.sh

file_name=$(basename "$BATS_TEST_FILENAME" .bats)

setup_file() {
  setup_test "${file_name}"
}

teardown_file() {
  teardown_test "${file_name}"
}

## add below the platform that should test the demo
# bats test_tags=platform:imx95
@test "Flutter Internet Radio" {

  run -0 clean_kernel_logs

  run -0 docker compose -f "$COMPOSE_FILE" top "${file_name}" | grep flutter-client

  run -0 gpu_kernel_logs
}
