# Renders the starship prompt in a set of scenarios and resolves every cell to
# the RGB colors a terminal theme would actually paint, so the prompt can be
# previewed under either Cyclotron theme and checked for contrast.
#
# Shared by `preview` and `contrast_test.rb`. Plain Ruby 2.6 — the macOS
# system Ruby — with no gems.

require 'open3'
require 'tmpdir'
require 'fileutils'

module Prompt
  ROOT = File.expand_path('..', __dir__)
  CONFIG = File.join(ROOT, 'starship.toml')
  THEMES_DIR = File.join(ROOT, 'ghostty', 'themes')

  # WCAG 2.x thresholds: SC 1.4.3 for text, SC 1.4.11 for the edges that give
  # the bar its shape (fills against each other and against the background).
  TEXT_MIN = 4.5
  EDGE_MIN = 3.0

  # Powerline separators. A wedge (E0B0/E0B2) is a solid triangle in its
  # foreground on its background, so it has two surfaces; a thin chevron
  # (E0B1/E0B3) is a line drawn on its background.
  WEDGE_RIGHT = "\u{E0B0}"
  THIN_RIGHT  = "\u{E0B1}"
  WEDGE_LEFT  = "\u{E0B2}"
  THIN_LEFT   = "\u{E0B3}"
  SEPARATORS = [WEDGE_RIGHT, THIN_RIGHT, WEDGE_LEFT, THIN_LEFT].freeze

  # ---------------------------------------------------------------------------
  # Color math
  # ---------------------------------------------------------------------------

  module Color
    module_function

    def rgb(hex)
      hex.delete('#').scan(/../).map { |c| c.to_i(16) }
    end

    def luminance(hex)
      r, g, b = rgb(hex).map do |c|
        c /= 255.0
        c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4
      end
      0.2126 * r + 0.7152 * g + 0.0722 * b
    end

    def contrast(a, b)
      hi, lo = [luminance(a), luminance(b)].sort.reverse
      (hi + 0.05) / (lo + 0.05)
    end
  end

  # ---------------------------------------------------------------------------
  # Themes — read straight from the Ghostty theme files
  # ---------------------------------------------------------------------------

  class Theme
    attr_reader :name, :fg, :bg, :palette

    def self.all
      Dir[File.join(THEMES_DIR, '*')].sort.map { |path| load(path) }
    end

    def self.load(path)
      values = {}
      palette = {}
      File.foreach(path) do |line|
        next unless line =~ /\A\s*([\w-]+)\s*=\s*(.+?)\s*\z/
        key, value = Regexp.last_match(1), Regexp.last_match(2)
        if key == 'palette'
          index, hex = value.split('=', 2)
          palette[index.to_i] = hex.strip
        else
          values[key] = value
        end
      end
      new(File.basename(path), values.fetch('foreground'), values.fetch('background'), palette)
    end

    def initialize(name, fg, bg, palette)
      @name, @fg, @bg, @palette = name, fg, bg, palette
    end

    # A starship color as the terminal sends it: :default, an index 0-255, or
    # an [r, g, b] triple.
    def resolve(color, default)
      case color
      when :default then default
      when Integer then palette.fetch(color) { xterm256(color) }
      when Array then format('#%02x%02x%02x', *color)
      end
    end

    private

    def xterm256(n)
      if n >= 232
        v = 8 + (n - 232) * 10
        format('#%02x%02x%02x', v, v, v)
      else
        n -= 16
        steps = [0, 95, 135, 175, 215, 255]
        format('#%02x%02x%02x', steps[n / 36], steps[(n / 6) % 6], steps[n % 6])
      end
    end
  end

  # ---------------------------------------------------------------------------
  # ANSI parsing — one Cell per printed character
  # ---------------------------------------------------------------------------

  Cell = Struct.new(:char, :fg, :bg, :inverse, :bold) do
    def separator?
      SEPARATORS.include?(char)
    end

    def blank?
      char.strip.empty?
    end

    # The colors this cell paints under a theme, with reverse video applied.
    def paint(theme)
      f = theme.resolve(fg, theme.fg)
      b = theme.resolve(bg, theme.bg)
      inverse ? [b, f] : [f, b]
    end

    # The colors showing at the cell's left and right edges.
    def edges(theme)
      f, b = paint(theme)
      case char
      when WEDGE_RIGHT then [f, b]
      when WEDGE_LEFT then [b, f]
      else [b, b]
      end
    end
  end

  module Ansi
    module_function

    def cells(text)
      state = { fg: :default, bg: :default, inverse: false, bold: false }
      cells = []
      # Strip shell prompt markers (bash \[ \], zsh %{ %}) in case starship
      # thinks it's talking to one.
      text = text.gsub(/[\x01\x02]|%\{|%\}/, '')
      text.scan(/\e\[([\d;]*)([A-Za-z])|(\e[^\[])|([^\e])/m) do |params, final, _other, char|
        if char
          next if char == "\n" || char == "\r"
          cells << Cell.new(char, state[:fg], state[:bg], state[:inverse], state[:bold])
        elsif final == 'm'
          apply_sgr(state, params)
        end
      end
      cells
    end

    def apply_sgr(state, params)
      codes = params.split(';').map(&:to_i)
      codes = [0] if codes.empty?
      until codes.empty?
        code = codes.shift
        case code
        when 0 then state.merge!(fg: :default, bg: :default, inverse: false, bold: false)
        when 1 then state[:bold] = true
        when 22 then state[:bold] = false
        when 7 then state[:inverse] = true
        when 27 then state[:inverse] = false
        when 30..37 then state[:fg] = code - 30
        when 90..97 then state[:fg] = code - 90 + 8
        when 39 then state[:fg] = :default
        when 40..47 then state[:bg] = code - 40
        when 100..107 then state[:bg] = code - 100 + 8
        when 49 then state[:bg] = :default
        when 38, 48
          key = code == 38 ? :fg : :bg
          mode = codes.shift
          state[key] = mode == 5 ? codes.shift : codes.shift(3)
        end
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Scenarios — throwaway directories in the states the prompt reacts to
  # ---------------------------------------------------------------------------

  # `root` simulates a root login; `openspec` is the text the right prompt
  # should show for the scenario's OpenSpec change.
  Scenario = Struct.new(:name, :description, :setup, :root, :openspec)

  GIT_ENV = {
    'GIT_AUTHOR_NAME' => 'Preview', 'GIT_AUTHOR_EMAIL' => 'preview@example.invalid',
    'GIT_COMMITTER_NAME' => 'Preview', 'GIT_COMMITTER_EMAIL' => 'preview@example.invalid',
    'GIT_CONFIG_GLOBAL' => '/dev/null', 'GIT_CONFIG_NOSYSTEM' => '1'
  }.freeze

  def self.git(dir, *args)
    out, status = Open3.capture2e(GIT_ENV, 'git', '-C', dir, *args)
    raise "git #{args.join(' ')} failed: #{out}" unless status.success?
    out
  end

  def self.init_repo(dir)
    git(dir, 'init', '-q', '-b', 'main')
    File.write(File.join(dir, 'README'), "hello\n")
    git(dir, 'add', 'README')
    git(dir, 'commit', '-q', '-m', 'init')
  end

  # An OpenSpec change, as the files `openspec list` reads: `tasks` is its
  # tasks.md, or nil while the change is still being planned.
  def self.init_change(dir, name, tasks)
    change = File.join(dir, 'openspec', 'changes', name)
    FileUtils.mkdir_p(change)
    File.write(File.join(change, '.openspec.yaml'), "schema: spec-driven\n")
    File.write(File.join(change, 'tasks.md'), tasks) if tasks
  end

  # Whether the OpenSpec segment can render at all on this machine.
  def self.openspec?
    %w[openspec jq].all? { |tool| system('command', '-v', tool, out: File::NULL, err: File::NULL) }
  end

  SCENARIOS = [
    Scenario.new('plain', 'outside a git repository', ->(dir) {}),
    Scenario.new('clean', 'clean repository on main', ->(dir) { init_repo(dir) }),
    Scenario.new('dirty', 'modified, staged, untracked, stashed, ahead of upstream', lambda do |dir|
      init_repo(dir)
      git(dir, 'branch', 'upstream')
      git(dir, 'branch', '-q', '--set-upstream-to=upstream')
      File.write(File.join(dir, 'README'), "hello again\n")
      git(dir, 'commit', '-qam', 'ahead')
      File.write(File.join(dir, 'stash'), "s\n")
      git(dir, 'add', 'stash')
      git(dir, 'stash', '-q')
      File.write(File.join(dir, 'staged'), "s\n")
      git(dir, 'add', 'staged')
      File.write(File.join(dir, 'README'), "modified\n")
      File.write(File.join(dir, 'untracked'), "u\n")
    end),
    Scenario.new('detached', 'detached HEAD', lambda do |dir|
      init_repo(dir)
      git(dir, 'checkout', '-q', '--detach')
    end),
    Scenario.new('root', 'logged in as root (simulated)', ->(dir) { init_repo(dir) }, true),
    Scenario.new('change', 'OpenSpec change under way, one more active', lambda do |dir|
      init_repo(dir)
      init_change(dir, 'tidy-imports', nil)
      init_change(dir, 'add-search', "- [x] 1.1 Index\n- [x] 1.2 Query\n- [ ] 1.3 Rank\n")
    end, false, 'add-search 2/3 +1'),
    Scenario.new('planning', 'OpenSpec change with no tasks yet, outside a git repository', lambda do |dir|
      init_change(dir, 'add-search', nil)
    end, false, 'add-search → proposal')
  ].freeze

  # ---------------------------------------------------------------------------
  # Rendering
  # ---------------------------------------------------------------------------

  Rendering = Struct.new(:scenario, :left, :right, :left_raw, :right_raw)

  def self.render(scenario, config: CONFIG, width: 120)
    Dir.mktmpdir('starship-preview') do |tmp|
      dir = File.join(tmp, 'project')
      FileUtils.mkdir_p(dir)
      scenario.setup.call(dir)
      config = rooted_config(config, tmp) if scenario.root

      # XDG_CONFIG_HOME is how the config finds its scripts, HOME being a
      # throwaway here.
      env = GIT_ENV.merge('STARSHIP_CONFIG' => config, 'STARSHIP_SHELL' => nil, 'XDG_CONFIG_HOME' => ROOT,
                          'STARSHIP_LOG' => 'error', 'STARSHIP_CACHE' => tmp, 'PWD' => dir, 'HOME' => tmp)
      sides = [[], ['--right']].map do |extra|
        out, err, status = Open3.capture3(env, 'starship', 'prompt', '--path', dir, '--logical-path', dir,
                                          '--terminal-width', width.to_s, *extra, chdir: dir)
        raise "starship prompt failed: #{err}" unless status.success?
        out.force_encoding('UTF-8')
      end
      Rendering.new(scenario, Ansi.cells(sides[0]), Ansi.cells(sides[1]), *sides)
    end
  end

  # Starship decides root-ness from the real euid, so root is simulated by
  # giving the ordinary user the root style.
  def self.rooted_config(config, tmp)
    toml = File.read(config)
    root_style = toml[/^style_root\s*=\s*(.+)$/, 1] or raise 'no style_root in config'
    path = File.join(tmp, 'starship-root.toml')
    File.write(path, toml.sub(/^style_user\s*=.*$/) { "style_user = #{root_style}" })
    path
  end

  # ---------------------------------------------------------------------------
  # Contrast checks
  # ---------------------------------------------------------------------------

  Check = Struct.new(:kind, :where, :fg, :bg, :ratio, :min) do
    def pass?
      ratio >= min
    end
  end

  # Every contrast that matters in one side of the prompt:
  #
  #   :text   each run of printed characters against its own fill
  #   :edge   a wedge's triangle against the fill behind it, and any place
  #           two neighboring cells (or a cell and the terminal background
  #           at either end) show different colors without one
  #   :line   a thin chevron against the fill it's drawn on
  def self.checks(cells, theme)
    checks = []

    cells.chunk_while { |a, b| !a.separator? && !b.separator? && a.paint(theme) == b.paint(theme) }
         .each do |run|
      next if run.first.separator?
      text = run.map(&:char).join
      next if text.strip.empty?
      fg, bg = run.first.paint(theme)
      checks << Check.new(:text, text.strip, fg, bg, Color.contrast(fg, bg), TEXT_MIN)
    end

    cells.each_with_index do |cell, i|
      next unless cell.separator?
      fg, bg = cell.paint(theme)
      next if fg == bg
      kind = [THIN_RIGHT, THIN_LEFT].include?(cell.char) ? :line : :edge
      name = kind == :line ? 'divider' : 'wedge'
      checks << Check.new(kind, "#{name} #{label(cells[0...i], cells[(i + 1)..-1])}", fg, bg, Color.contrast(fg, bg), EDGE_MIN)
    end

    edges = [[theme.bg, theme.bg]] + cells.map { |c| c.edges(theme) } + [[theme.bg, theme.bg]]
    edges.each_cons(2).with_index do |(left, right), i|
      a, b = left[1], right[0]
      next if a == b
      checks << Check.new(:edge, "fills meet #{label(cells[0...i], cells[i..-1])}", a, b, Color.contrast(a, b), EDGE_MIN)
    end

    checks
  end

  # Shape mistakes that contrast alone won't catch. A thin divider splits two
  # segments sharing one fill, so the fill must run unbroken through it: a
  # divider on a different fill from either neighbor looks like a stray
  # notch, even when every color pair in it passes.
  def self.shape_problems(cells, theme)
    edges = [[theme.bg, theme.bg]] + cells.map { |c| c.edges(theme) } + [[theme.bg, theme.bg]]
    cells.each_with_index.map do |cell, i|
      next unless [THIN_RIGHT, THIN_LEFT].include?(cell.char)
      fill = cell.paint(theme)[1]
      before, after = edges[i][1], edges[i + 2][0]
      next if before == fill && after == fill
      "divider #{label(cells[0...i], cells[(i + 1)..-1])} sits on #{fill} " \
        "between #{before} and #{after}"
    end.compact
  end

  # Names a point in the prompt by the words on either side of it.
  def self.label(before, after)
    before = Array(before).reject(&:separator?).map(&:char).join.split.last
    after = Array(after).reject(&:separator?).map(&:char).join.split.first
    "#{before || '|'} → #{after || '|'}"
  end

  # ---------------------------------------------------------------------------
  # Truecolor output, for previewing a theme other than the terminal's own
  # ---------------------------------------------------------------------------

  def self.truecolor(cells, theme)
    last = nil
    out = cells.map do |cell|
      f, b = cell.paint(theme)
      sgr = [cell.bold ? 1 : 22, '38;2', *Color.rgb(f), '48;2', *Color.rgb(b)].join(';')
      prefix = sgr == last ? '' : "\e[#{sgr}m"
      last = sgr
      prefix + cell.char
    end
    out.join + "\e[0m"
  end
end
