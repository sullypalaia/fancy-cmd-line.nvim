# fancy-cmd-line.nvim

## Overview

This plugin provides much nicer, customizable UI for the Neovim command line using nui.nvim and a custom handler for _ext\_cmdline_.

Message popups use white text with red borders for errors and green borders for informational messages. Customize the border colors with the `FancyCmdLineError` and `FancyCmdLineInfo` highlight groups, and the text color with `FancyCmdLineText`.

## Features

Through `opts`, you can configure features:
- `animation_duration` (number): the duration (in ms) of the animation when opening and closing the command line (default: 200)
- `animation_offset` (number): the offset (in ms) of the animation when opening and closing the command line (default: 2)
- `color` (string): the color of the command line (default: "#5beb92")
- `border_style` (string): the style of the nui.nvim popup border (default: "rounded")
- `timeout` (number): the timeout (in ms) for the command line to close automatically (default: 3000)

## Installation

Assuming the plugin is in the _runtimepath_, the setup function can be called with `require("fancy-cmd-line").setup({})` (or with your preferred plugin manager).
