#!/bin/bash
# puts folders + hosts back, then removes everything
exec sudo "$(dirname "$0")/boundary" uninstall
