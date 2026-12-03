#!/bin/bash
# Runs the unit tests for Ultima's logic (ranking, calculator, conversions, rules).
set -euo pipefail
cd "$(dirname "$0")/.."
swift test 2>&1 | tail -40
