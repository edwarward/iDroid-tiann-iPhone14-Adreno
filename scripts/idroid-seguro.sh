#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Compatibility entry point for callers of the former launcher.
exec bash "$(dirname "$0")/../maestro.sh" "$@"
