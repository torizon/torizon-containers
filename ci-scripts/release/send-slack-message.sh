#!/bin/sh

# Copyright (c) 2019-2026 Toradex AG
# SPDX-License-Identifier: MIT

if [ $# -ne 3 ]; then
  echo "Usage: $0 <channel_id> <slack_token> <message>" >&2
  exit 1
fi

channel_id="$1"
slack_token="$2"
message="$3"

# -sS: hide the progress bar but still show errors
# --fail-with-body: exit with error on HTTP >= 400
response=$(curl -sS --fail-with-body -X POST \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer $slack_token" \
  -d "{\"channel\": \"$channel_id\", \"text\": \"$message\"}" \
  https://slack.com/api/chat.postMessage) || {
  echo "Request to Slack failed: $response" >&2
  exit 1
}

echo "$response"

# Slack returns HTTP 200 even on errors, so check the "ok" field
if ! echo "$response" | grep -q '"ok":true'; then
  echo "Failed to send Slack message to channel $channel_id" >&2
  exit 1
fi
