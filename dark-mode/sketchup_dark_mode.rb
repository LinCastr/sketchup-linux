# frozen_string_literal: true
# ==============================================================================
# SketchUp Dark Mode Extension
# Modern Dark Mode for SketchUp 2024-2027 (Qt 6 UI + DWM Titlebar + 3D Viewport)
# Fork with Wine/Linux support and a Graphite theme; based on
# https://github.com/jakubix30/sketchup-dark-mode (MIT).
# ==============================================================================

require 'sketchup.rb'
require 'extensions.rb'

module SketchupDarkMode
  PLUGIN_DIR = File.dirname(__FILE__)
  EXTENSION_ID = 'SketchupDarkMode'
  VERSION = '1.1.4-linux.1'

  unless file_loaded?(__FILE__)
    ext = SketchupExtension.new('SketchUp Dark Mode', File.join(PLUGIN_DIR, 'sketchup_dark_mode', 'loader'))
    locale = (Sketchup.respond_to?(:get_locale) ? Sketchup.get_locale.to_s.downcase : 'en')
    if locale.start_with?('pl')
      ext.description = 'Nowoczesny tryb ciemny (Dark Mode) dla SketchUp 2025 – stylizuje interfejs Qt6, pasek tytułu Windows oraz obszar roboczy 3D (PL / EN).'
    else
      ext.description = 'Dark mode for SketchUp 2024-2027 on Windows and Wine – styles the Qt 6 UI and the 3D viewport. Themes: Default, Graphite.'
    end
    ext.version     = VERSION
    ext.creator     = 'jakubix30, LinCastr (Wine fork)'
    ext.copyright   = '2026'

    Sketchup.register_extension(ext, true)
    file_loaded(__FILE__)
  end
end
