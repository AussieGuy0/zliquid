# frozen_string_literal: true

# Liquid Spec Adapter for zliquid (Zig implementation)
#
# This adapter bridges liquid-spec to zliquid by calling the zliquid CLI.
# Run with: liquid-spec run zliquid_adapter.rb

require "json"
require "open3"
require "tempfile"
require "set"
require "date"

# Path to the zliquid executable
ZLIQUID_BIN = File.expand_path("zig-out/bin/zig", __dir__)

LiquidSpec.setup do |ctx|
  # Load liquid gem (required by liquid-spec for reference implementation)
  require "liquid"

  # Verify zliquid binary exists
  unless File.executable?(ZLIQUID_BIN)
    raise "zliquid binary not found at #{ZLIQUID_BIN}. Run 'zig build' first."
  end
  ctx[:zliquid_bin] = ZLIQUID_BIN
end

# Debug flag - set to true to enable debug output
DEBUG = ENV['ZLIQUID_DEBUG'] == '1'

LiquidSpec.configure do |config|
  # Start with basics suite - essential Liquid features
  config.suite = :liquid_ruby

  # Run the specs for both error modes: raised errors, and errors rendered
  # inline (zliquid's --inline-errors).
  config.render_error_modes = [:raise, :inline]

  # Optional behaviors the reference Ruby adapter also leaves out: newer
  # strict2 rules, Shopify's own error format and tags, and Ruby-specific
  # drop and environment details.
  config.missing_features = [
    :self_environment_shadowing, :drop_class_output, :shopify_tags, :shopify_objects,
    :shopify_filters, :shopify_includes, :shopify_blank, :shopify_error_handling,
    :shopify_error_format, :shopify_string_access, :range_resource_limits,
    :strict2_blank_body_errors,
  ]

  # Optional: uncomment to filter to specific tests
  # config.filter = /assign/
end

# Compile step: store the template source in context
# (zliquid doesn't have a separate compile step from Ruby)
LiquidSpec.compile do |ctx, source, parse_options|
  if DEBUG
    File.open("/tmp/zliquid_debug.log", "a") do |f|
      f.puts "=== Compile ==="
      f.puts "Source: #{source.inspect}"
      f.puts "Options: #{parse_options.inspect}"
    end
  end
  # Store source in context for render step
  ctx[:template_source] = source
  ctx[:strict] = [:strict, :strict2].include?(parse_options[:error_mode]&.to_sym)

  # Report syntax errors at compile time, as Liquid::SyntaxError (the class
  # liquid-spec expects), by parsing without rendering.
  template_file = Tempfile.new(["liquid_template", ".liquid"])
  template_file.write(source)
  template_file.close
  args = [ctx[:zliquid_bin], "render", "--template", template_file.path, "--check"]
  args << "--strict" if ctx[:strict]
  _stdout, stderr, status = Open3.capture3(*args)
  template_file.unlink
  unless status.success?
    message = stderr.force_encoding(Encoding::UTF_8).strip
    if (m = message.match(/\ALiquid syntax error(?: \(line (\d+)\))?: (.*)\z/m))
      error = Liquid::SyntaxError.new(m[2])
      error.line_number = m[1].to_i if m[1]
      raise error
    end
    raise Liquid::SyntaxError, message
  end
end

# Convert a value to JSON-safe form, handling Drops and other Ruby objects
def to_json_safe(value, seen = Set.new)
  # Prevent infinite recursion
  obj_id = value.object_id
  return nil if seen.include?(obj_id)
  seen = seen + [obj_id]

  case value
  when NilClass, TrueClass, FalseClass, Numeric, String
    value
  when Time, Date
    # Liquid renders times and dates with to_s ("2006-07-05 10:00:00 -0400"),
    # which zliquid's date filter parses.
    value.to_s
  when Hash
    value.transform_values { |v| to_json_safe(v, seen) }
  when Array
    value.map { |v| to_json_safe(v, seen) }
  when Liquid::Drop
    # Drops can't be serialized - return nil
    nil
  else
    # For other objects, try to convert to basic types
    if value.respond_to?(:to_h)
      to_json_safe(value.to_h, seen)
    elsif value.respond_to?(:to_a)
      to_json_safe(value.to_a, seen)
    elsif value.respond_to?(:to_s)
      value.to_s
    else
      nil
    end
  end
end

# Render step: call zliquid CLI
LiquidSpec.render do |ctx, assigns, render_options|
  source = ctx[:template_source]

  # Write template to temp file
  template_file = Tempfile.new(["liquid_template", ".liquid"])
  template_file.write(source)
  template_file.close

  # Convert assigns to JSON-safe values
  safe_assigns = to_json_safe(assigns)

  # Write context to temp file as JSON
  context_file = Tempfile.new(["liquid_context", ".json"])
  context_file.write(JSON.generate(safe_assigns))
  context_file.close

  # Partials for include/render: liquid-spec's in-memory file system, passed
  # as a JSON object of name -> source.
  partials_file = nil
  file_system = render_options.dig(:registers, :file_system)
  if file_system.respond_to?(:to_h)
    partials = file_system.to_h.dup
    error_message = file_system.instance_variable_get(:@error_message)
    partials["_error-message"] = error_message if error_message
    partials_file = Tempfile.new(["liquid_partials", ".json"])
    partials_file.write(JSON.generate(partials))
    partials_file.close
  end

  if DEBUG
    File.open("/tmp/zliquid_debug.log", "a") do |f|
      f.puts "=== Render ==="
      f.puts "Template source: #{source.inspect}"
      f.puts "Assigns: #{assigns.inspect}"
      f.puts "Safe assigns: #{safe_assigns.inspect}"
      f.puts "JSON: #{JSON.generate(safe_assigns)}"
      f.puts "Render options: #{render_options.inspect}"
    end
  end

  begin
    # Call zliquid render
    args = [
      ctx[:zliquid_bin],
      "render",
      "--template", template_file.path,
      "--context", context_file.path,
      # liquid-spec freezes Time.now; pass it so 'now' and 'today' match.
      "--now", Time.now.to_i.to_s,
    ]
    args += ["--partials-json", partials_file.path] if partials_file
    args << "--strict" if ctx[:strict]
    # Errors are rendered into the output unless the spec expects them raised.
    args << "--inline-errors" unless render_options[:strict_errors]
    stdout, stderr, status = Open3.capture3(*args)
    # Output is UTF-8 whatever the locale says (it may be read as ASCII);
    # invalid UTF-8 (e.g. from base64_decode) stays binary, as in Ruby.
    [stdout, stderr].each do |s|
      s.force_encoding(Encoding::UTF_8)
      s.force_encoding(Encoding::BINARY) unless s.valid_encoding?
    end

    if DEBUG
      File.open("/tmp/zliquid_debug.log", "a") do |f|
        f.puts "Stdout: #{stdout.inspect}"
        f.puts "Stderr: #{stderr.inspect}"
        f.puts "Exit code: #{status.exitstatus}"
      end
    end

    if status.success?
      stdout
    else
      # Return error message if render failed
      if render_options[:strict_errors]
        raise stderr.empty? ? "Render failed with exit code #{status.exitstatus}" : stderr
      else
        # In non-strict mode, return the error as output (zliquid already
        # prefixes it with "Liquid error: ")
        stderr.strip
      end
    end
  ensure
    template_file.unlink
    context_file.unlink
    partials_file&.unlink
  end
end
