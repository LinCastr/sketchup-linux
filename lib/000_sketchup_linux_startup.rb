# frozen_string_literal: true

# Avoid repeated RubyGems load path probes when opening a model under Wine.
# Register only bundled default gems without an alternative installed version.
if ENV['SU_FAST_RUBY'] == '1' && defined?(Gem) && Gem.respond_to?(:find_default_spec)
  %w[uri digest json fileutils net/http openssl pathname set tempfile time zlib].each do |feature|
    spec = Gem.find_default_spec(feature)
    next unless spec&.default_gem? && !Gem.loaded_specs.key?(spec.name)
    next unless spec.loaded_from.to_s.tr('\\', '/').include?('/Tools/gems/')
    next unless Gem::Specification.find_all_by_name(spec.name).map(&:version).uniq == [spec.version]

    spec.activate
  rescue LoadError, StandardError => error
    warn "sketchup-linux: skipped #{feature} (#{error.class})"
  end
end
