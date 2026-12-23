# frozen_string_literal: true

# SketchUp can load its bundled uri.rb before RubyGems records the default
# gem as active. Further require calls then probe every load path under Wine.
if ENV['SU_ACTIVATE_URI'] != '0'
  # Other extensions may load URI several seconds after this file.
  attempts = 0
  timer = UI.start_timer(0.25, true) do
    attempts += 1
    ready = defined?(URI::VERSION) && defined?(Gem)
    next unless ready || attempts >= 80

    UI.stop_timer(timer)
    next unless ready
    next unless Gem.respond_to?(:find_default_spec) && !Gem.loaded_specs.key?('uri')
    next unless $LOADED_FEATURES.any? { |f| f.tr('\\', '/').end_with?('/Tools/RubyStdLib/uri.rb') }

    spec = Gem.find_default_spec('uri')
    next unless spec&.default_gem? && spec.version.to_s == URI::VERSION

    spec.activate
  rescue LoadError, StandardError => error
    warn "sketchup-linux: leaving URI activation to RubyGems (#{error.class})"
  end
end
