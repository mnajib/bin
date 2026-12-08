#!/usr/bin/env bash

nix-shell -p uv --run 'DATA_DIR=~/.open-webui uvx --python 3.12 open-webui@latest serve'
