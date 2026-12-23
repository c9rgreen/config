#!/usr/bin/env ruby
# Checks that every segment of the starship prompt stays readable under both
# Cyclotron themes.
#
#   ruby ~/.config/starship/contrast_test.rb
#   ruby ~/.config/starship/contrast_test.rb -n /dirty/     # one scenario
#
# The prompt is rendered for real (`starship prompt`) in throwaway
# directories — outside a repo, clean, dirty, detached, as root, and with an
# OpenSpec change in and out of a repo — and each printed cell is resolved to the RGB the Ghostty theme would paint.
# Then, per WCAG 2.x:
#
#   text  ≥ 4.5:1   each run of text against its own fill (SC 1.4.3)
#   edge  ≥ 3:1     each wedge against the fill behind it, and every place
#                   two fills, or a fill and the terminal background, meet
#                   (SC 1.4.11) — the edges are what make the bar read as
#                   segments at all
#   line  ≥ 3:1     each thin divider against the fill it sits on

require 'minitest/autorun'
require_relative 'prompt'

class PromptContrastTest < Minitest::Test
  RENDERINGS = Hash.new { |h, scenario| h[scenario] = Prompt.render(scenario) }

  def test_themes_are_found
    names = Prompt::Theme.all.map(&:name)
    assert_includes names, 'cyclotron_dark'
    assert_includes names, 'cyclotron_light'
  end

  Prompt::SCENARIOS.each do |scenario|
    define_method("test_#{scenario.name}_renders") do
      skip 'openspec or jq is not installed' if scenario.openspec && !Prompt.openspec?
      rendering = RENDERINGS[scenario]
      refute_empty rendering.left, 'left prompt rendered nothing'
      assert_includes rendering.left.map(&:char).join, 'project', 'left prompt is missing the path'
      if scenario.name == 'plain'
        assert_empty rendering.right.reject(&:blank?), 'right prompt should vanish outside a repo'
      else
        refute_empty rendering.right, 'right prompt rendered nothing'
      end
      if scenario.openspec
        assert_includes rendering.right.map(&:char).join, "§ #{scenario.openspec} ", 'right prompt is missing the change'
      end
    end

    Prompt::Theme.all.each do |theme|
      define_method("test_#{scenario.name}_contrast_in_#{theme.name}") do
        rendering = RENDERINGS[scenario]
        checks = { 'left' => rendering.left, 'right' => rendering.right }.flat_map do |side, cells|
          Prompt.checks(cells, theme).map { |check| [side, check] }
        end
        refute_empty checks, 'no segments were checked'

        failures = checks.reject { |_, check| check.pass? }
        assert failures.empty?, failure_report(scenario, theme, failures)
      end

      define_method("test_#{scenario.name}_dividers_in_#{theme.name}") do
        rendering = RENDERINGS[scenario]
        problems = Prompt.shape_problems(rendering.left, theme) + Prompt.shape_problems(rendering.right, theme)
        assert problems.empty?, "#{scenario.description}, #{theme.name}:\n  #{problems.join("\n  ")}"
      end
    end
  end

  private

  def failure_report(scenario, theme, failures)
    lines = failures.map do |side, c|
      format('  %-5s %-4s %-46s %s on %s  %5.2f:1 (needs %.1f)',
             side, c.kind, c.where[0, 46], c.fg, c.bg, c.ratio, c.min)
    end
    "#{scenario.description}, #{theme.name}: #{failures.size} below threshold\n#{lines.join("\n")}"
  end
end
