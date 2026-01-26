#!/usr/bin/env ruby
# frozen_string_literal: true

# Simple test runner for zliquid
# Tests core Liquid functionality without external gem dependencies

require "json"
require "open3"

ZLIQUID_BIN = File.expand_path("zig-out/bin/zig", __dir__)

class ZliquidTest
  attr_reader :passed, :failed, :errors

  def initialize
    @passed = 0
    @failed = 0
    @errors = []
  end

  def render(template, context = {})
    template_file = "/tmp/zliquid_test_#{$$}.liquid"
    context_file = "/tmp/zliquid_test_#{$$}.json"

    File.write(template_file, template)
    File.write(context_file, JSON.generate(context))

    stdout, stderr, status = Open3.capture3(
      ZLIQUID_BIN,
      "render",
      "--template", template_file,
      "--context", context_file
    )

    File.delete(template_file) rescue nil
    File.delete(context_file) rescue nil

    raise "Render error: #{stderr}" unless status.success?
    stdout
  end

  def test(name, template:, context: {}, expected:)
    actual = render(template, context)
    if actual == expected
      @passed += 1
      puts "  \e[32m✓\e[0m #{name}"
    else
      @failed += 1
      @errors << { name: name, expected: expected, actual: actual }
      puts "  \e[31m✗\e[0m #{name}"
      puts "    Expected: #{expected.inspect}"
      puts "    Actual:   #{actual.inspect}"
    end
  rescue => e
    @failed += 1
    @errors << { name: name, error: e.message }
    puts "  \e[31m✗\e[0m #{name}"
    puts "    Error: #{e.message}"
  end

  def report
    puts
    puts "=" * 60
    puts "Results: #{@passed} passed, #{@failed} failed"
    puts "=" * 60
  end
end

# Run tests
tester = ZliquidTest.new

puts "\n=== Basic Variables ==="
tester.test "simple variable",
  template: "{{ name }}",
  context: { "name" => "World" },
  expected: "World"

tester.test "variable with text",
  template: "Hello {{ name }}!",
  context: { "name" => "World" },
  expected: "Hello World!"

tester.test "nested object access",
  template: "{{ user.name }}",
  context: { "user" => { "name" => "Alice" } },
  expected: "Alice"

tester.test "array access",
  template: "{{ items[0] }}",
  context: { "items" => ["apple", "banana"] },
  expected: "apple"

puts "\n=== Filters ==="
tester.test "upcase filter",
  template: "{{ name | upcase }}",
  context: { "name" => "hello" },
  expected: "HELLO"

tester.test "downcase filter",
  template: "{{ name | downcase }}",
  context: { "name" => "HELLO" },
  expected: "hello"

tester.test "capitalize filter",
  template: "{{ name | capitalize }}",
  context: { "name" => "hello world" },
  expected: "Hello world"

tester.test "size filter on string",
  template: "{{ name | size }}",
  context: { "name" => "hello" },
  expected: "5"

tester.test "size filter on array",
  template: "{{ items | size }}",
  context: { "items" => [1, 2, 3] },
  expected: "3"

tester.test "default filter",
  template: "{{ name | default: 'Guest' }}",
  context: {},
  expected: "Guest"

tester.test "join filter",
  template: "{{ items | join: ', ' }}",
  context: { "items" => ["a", "b", "c"] },
  expected: "a, b, c"

tester.test "reverse filter",
  template: "{{ items | reverse | join: '' }}",
  context: { "items" => ["a", "b", "c"] },
  expected: "cba"

puts "\n=== Assign Tag ==="
tester.test "assign variable",
  template: "{% assign x = 'hello' %}{{ x }}",
  context: {},
  expected: "hello"

tester.test "assign with filter",
  template: "{% assign x = 'hello' | upcase %}{{ x }}",
  context: {},
  expected: "HELLO"

puts "\n=== If/Else ==="
tester.test "if true",
  template: "{% if show %}yes{% endif %}",
  context: { "show" => true },
  expected: "yes"

tester.test "if false",
  template: "{% if show %}yes{% endif %}",
  context: { "show" => false },
  expected: ""

tester.test "if/else",
  template: "{% if show %}yes{% else %}no{% endif %}",
  context: { "show" => false },
  expected: "no"

tester.test "if/elsif/else",
  template: "{% if x == 1 %}one{% elsif x == 2 %}two{% else %}other{% endif %}",
  context: { "x" => 2 },
  expected: "two"

tester.test "comparison operators",
  template: "{% if x > 5 %}big{% else %}small{% endif %}",
  context: { "x" => 10 },
  expected: "big"

puts "\n=== Unless ==="
tester.test "unless true",
  template: "{% unless show %}hidden{% endunless %}",
  context: { "show" => true },
  expected: ""

tester.test "unless false",
  template: "{% unless show %}hidden{% endunless %}",
  context: { "show" => false },
  expected: "hidden"

puts "\n=== For Loop ==="
tester.test "for loop basic",
  template: "{% for i in items %}{{ i }}{% endfor %}",
  context: { "items" => ["a", "b", "c"] },
  expected: "abc"

tester.test "for loop with range",
  template: "{% for i in (1..3) %}{{ i }}{% endfor %}",
  context: {},
  expected: "123"

tester.test "forloop.index",
  template: "{% for i in items %}{{ forloop.index }}{% endfor %}",
  context: { "items" => ["a", "b", "c"] },
  expected: "123"

tester.test "forloop.first/last",
  template: "{% for i in items %}{% if forloop.first %}[{% endif %}{{ i }}{% if forloop.last %}]{% endif %}{% endfor %}",
  context: { "items" => ["a", "b", "c"] },
  expected: "[abc]"

tester.test "for loop with limit",
  template: "{% for i in (1..10) limit:3 %}{{ i }}{% endfor %}",
  context: {},
  expected: "123"

tester.test "for loop with offset",
  template: "{% for i in (1..5) offset:2 %}{{ i }}{% endfor %}",
  context: {},
  expected: "345"

puts "\n=== Case/When ==="
tester.test "case/when basic",
  template: "{% case x %}{% when 1 %}one{% when 2 %}two{% else %}other{% endcase %}",
  context: { "x" => 1 },
  expected: "one"

tester.test "case/when else",
  template: "{% case x %}{% when 1 %}one{% when 2 %}two{% else %}other{% endcase %}",
  context: { "x" => 99 },
  expected: "other"

puts "\n=== Break/Continue ==="
tester.test "break in loop",
  template: "{% for i in (1..5) %}{% if i == 3 %}{% break %}{% endif %}{{ i }}{% endfor %}",
  context: {},
  expected: "12"

tester.test "continue in loop",
  template: "{% for i in (1..5) %}{% if i == 3 %}{% continue %}{% endif %}{{ i }}{% endfor %}",
  context: {},
  expected: "1245"

tester.report
exit(tester.failed > 0 ? 1 : 0)
