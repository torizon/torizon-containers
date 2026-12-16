#!/usr/bin/env bats

load ./kernel-helper.sh
load ./general-helper.sh

file_name=$(basename "$BATS_TEST_FILENAME" .bats)

setup_file() {
  setup_test "${file_name}"
}

teardown_file() {
  teardown_test "${file_name}"
}

# bats test_tags=platform:am62, platform:am62p, platform:am69, platform:imx8, platform:imx95, platform:sl1680
@test "ROS 2 Autonomous Mapping" {
  bats_require_minimum_version 1.5.0

  if [[ "$SOC_UDT" =~ am62l || "$SOC_UDT" =~ imx8dx ]]; then
    skip "This demo is unsupported on am62l and imx8dx"
  fi

  run -0 clean_kernel_logs

  run -0 docker compose -f "$COMPOSE_FILE" top "${file_name}" | grep "async_slam_toolbox_node"

  run -0 gpu_kernel_logs
}
