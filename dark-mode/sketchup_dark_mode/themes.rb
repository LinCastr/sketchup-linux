# frozen_string_literal: true

module SketchupDarkMode
  # Dark color schemes. Every color in dark_theme.qss, the Qt palette and the
  # viewport options is written in the 'default' scheme; other themes map those
  # colors to their own, so the stylesheet itself stays a single file.
  module Themes
    extend self

    DEFAULT_ID = 'default'

    # Graphite: tokens of the Graphite V3 palette.
    GRAPHITE_MAP = {
      # Surfaces
      '#1e1e1e' => '#191c20', # --cfg-in, --g-dark (fields, lists)
      '#252526' => '#1e2125', # --mm-frame (windows, trays)
      '#2d2d30' => '#292e34', # --mm-surface (buttons, combo boxes)
      '#333337' => '#30363d', # --j01-surface-raised
      '#3a3a3d' => '#343b44', # --mm-surface-hi
      '#37373d' => '#343b44',
      '#38383b' => '#343b44',
      '#38383c' => '#343b44',
      '#282828' => '#2a2f35', # --g-raised
      '#2a2a2d' => '#2a2f35',
      '#2a2d2e' => '#2a2f35',
      '#2e2e2e' => '#2a2f35',
      '#333333' => '#2a2f35',
      '#1a1a1c' => '#181b1f', # --j01-chrome
      '#141414' => '#181b1f',
      '#202022' => '#181b1f',
      '#222222' => '#181b1f',
      # Lines
      '#3e3e42' => '#414850', # --line
      '#424242' => '#434a53', # --j01-line
      '#454545' => '#434a53',
      '#454549' => '#434a53',
      '#4e4e52' => '#555d64', # --line2
      '#4f4f4f' => '#555d64',
      '#555555' => '#555d64',
      '#55555a' => '#555d64',
      # Text
      '#ffffff' => '#f4f5f6', # --mm-ink
      '#f1f1f1' => '#f4f6f7', # --tx
      '#e0e0e0' => '#c2c8ce', # --mut
      '#d4d4d4' => '#c2c8ce',
      '#cccccc' => '#bdc5ce', # --mm-muted
      # Accent: blue becomes the amber of the panel
      '#007acc' => '#ffb54c', # --mm-gold
      '#005a9e' => '#ffb54c',
      '#1177bb' => '#ffb54c',
      '#3794ff' => '#ffc46d', # --mm-gold-ink (links)
      '#094771' => '#443625', # --mm-gold-soft (selection)
      '#264f78' => '#443625',
      '#0e639c' => '#443625',
      # Viewport
      '#1e1e20' => '#1e2125', # background, --bg
      '#dedee0' => '#c2c8ce', # edges
      '#2b2a28' => '#2b3036', # ground, --card
      '#2a3340' => '#22272c', # sky, --panel
      '#36404c' => '#343b44', # horizon, --mm-surface-hi
      '#50a0f0' => '#ffb54c'  # guide lines
    }.freeze

    THEMES = {
      'default' => { map: {} },
      'graphite' => { map: GRAPHITE_MAP }
    }.freeze

    def ids
      THEMES.keys
    end

    # Unknown or missing values fall back to the neutral theme.
    def current_id
      id = Config['theme'].to_s
      THEMES.key?(id) ? id : DEFAULT_ID
    end

    def color(hex)
      THEMES[current_id][:map].fetch(hex.to_s.downcase, hex)
    end

    def stylesheet(qss)
      theme = THEMES[current_id]
      return qss if theme[:map].empty?

      qss.gsub(/#\h{6}\b/) { |hex| theme[:map].fetch(hex.downcase, hex) }
    end
  end
end
