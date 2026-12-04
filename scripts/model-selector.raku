#!/usr/bin/env raku
#
# model-selector.raku — Selkie TUI for choosing the active local LLM.
#
# Successor to model-select.raku with PRESENTATION-ADAPTIVE weight discovery.
# It recognises BOTH common GGUF folder layouts:
#
#   flat   : models/<Name>/<Name>.gguf            (weights directly in top dir)
#   nested : models/<Family>/<Quant>/<...>.gguf   (weights inside a quant subdir)
#
# Weight discovery is keyed off the quant subdir / split-file stem, so a nested
# layout like  Qwen4-35B-A3B/UD-Q8_K_XL/Qwen4-35B-A3B-UD-Q8_K_XL-0000N-of-0000M.gguf
# resolves to the SAME name the config uses (Qwen4-35B-A3B-UD-Q8_K_XL) and is
# therefore matched correctly instead of showing "missing model weights".
#
# - Complete (model + at least one config) entries are selectable.
# - Incomplete entries appear marked and are non-selectable.
# - The currently active model (via the llm-model.env symlink) is shown with ★.
# - Selecting a complete model asks for confirmation, then updates the
#   symlink and restarts llm-server.service (with a live spinner).
#
# Ctrl+Q quits.
# Pass --list to print the discovered table and exit (no TUI; for testing).

use Selkie::App;
use Selkie::Layout::VBox;
use Selkie::Layout::HBox;
use Selkie::Widget::Text;
use Selkie::Widget::ListView;
use Selkie::Widget::Border;
use Selkie::Widget::ConfirmModal;
use Selkie::Widget::Spinner;
use Selkie::Sizing;
use Selkie::Style;

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
constant $MODELS-ROOT = '/home/mdevine/AI/LLMs/models'.IO;
constant $CONFIG-ROOT = '/home/mdevine/.config/llm-models.d'.IO;
constant $SYMLINK     = '/home/mdevine/.config/llm-model.env'.IO;
constant @BACKENDS    = <Vulkan ROCm>;

# ---------------------------------------------------------------------------
# Weight discovery (presentation-adaptive)
# ---------------------------------------------------------------------------

# Strip a trailing split suffix like -00001-of-00002 from a filename stem.
sub strip-split(Str $s --> Str) {
    $s.subst(/"-" \d+ "-of-" \d+ $/, '');
}

# Canonical model name for a .gguf file: drop ".gguf", then drop split suffix.
sub gguf-stem(IO::Path $f --> Str) {
    my $base = $f.basename;
    my $ext  = $f.extension;
    my $stem = $base;
    if $ext.defined && $ext.chars && $base.ends-with('.' ~ $ext) {
        $stem = $base.substr(0, $base.chars - $ext.chars - 1);
    }
    return strip-split($stem);
}

# All .gguf files DIRECTLY inside a directory (non-recursive).
sub ggufs-in(IO::Path $dir) {
    return () unless $dir.d;
    $dir.dir.grep({ .f && .extension eq 'gguf' }).sort(*.basename).Array;
}

# Build one weight-unit record from the dir that directly holds the weights.
sub make-weight-unit(IO::Path $dir, IO::Path $top, @ggufs) {
    # The main weights file is the largest .gguf in the unit.
    my $main;
    my $best = -1;
    for @ggufs -> $g {
        my $sz = $g.s;
        if $sz > $best { $best = $sz; $main = $g; }
    }
    $main //= @ggufs.head;

    my $name = gguf-stem($main);

    # Aliases let a config match by canonical name, any split-file stem, the
    # quant subdir name, or the top-level family dir name — so either folder
    # presentation (and either naming choice) reconciles with the config.
    my %alias;
    %alias{$name}           = True;
    for @ggufs -> $g        { %alias{gguf-stem($g)} = True; }
    %alias{$dir.basename}   = True;
    %alias{$top.basename}   = True;

    return %(
        dir     => $dir,
        top     => $top,
        main    => $main,
        name    => $name,
        aliases => %alias,
        ggufs   => @ggufs,
    );
}

# Discover every weight unit, adapting to flat or nested layouts.
sub discover-weight-units() {
    my @units;
    return @units unless $MODELS-ROOT.d;

    for $MODELS-ROOT.dir.sort -> $top {
        next unless $top.d;
        next if $top.basename.starts-with('.');   # skip .cache & friends

        my @direct = ggufs-in($top);
        if @direct.elems {
            # FLAT: weights directly in the top-level dir. Do not descend —
            # aux subdirs like MTP/ would otherwise become phantom entries.
            @units.push: make-weight-unit($top, $top, @direct);
        }
        else {
            # NESTED: weights live in one or more quant subdirs.
            for $top.dir.sort -> $sub {
                next unless $sub.d;
                next if $sub.basename.starts-with('.');
                my @subg = ggufs-in($sub);
                next unless @subg.elems;
                @units.push: make-weight-unit($sub, $top, @subg);
            }
        }
    }
    return @units;
}

sub config-files(Str $backend) {
    my $dir = $CONFIG-ROOT.add($backend);
    return () unless $dir.d;
    $dir.dir
        .grep(*.extension eq 'env')
        .map(*.basename.subst(/\.env$/, ''))
        .Array;
}

sub discover-entries() {
    my @units = discover-weight-units();

    # Map every alias/name -> the weight units that can supply it.
    my %weights-for-name;
    for @units -> %u {
        for %u<aliases>.keys -> $alias {
            %weights-for-name{$alias}.push(%u);
        }
    }

    my %configs;   # name => list of backends that have a config
    for @BACKENDS -> $be {
        for config-files($be) -> $name {
            %configs{$name}.push($be);
        }
    }

    # Display names: union of config names and canonical weight-unit names.
    my @names = (|%configs.keys, |@units.map(*.<name>)).unique.sort;

    my @entries;
    for @names -> $name {
        my @backends   = |(%configs{$name} // []);
        my $has-config = @backends.elems > 0;
        my @units-for  = |(%weights-for-name{$name} // []);
        my $has-model  = @units-for.elems > 0;
        my $complete   = $has-model && $has-config;

        # Prefer Vulkan when both exist – must be a single Str
        my $preferred-backend = @backends.first({ $_ eq 'Vulkan' })
                             // @backends.head
                             // Nil;

        my $config-path = $preferred-backend.defined
            ?? $CONFIG-ROOT.add($preferred-backend).add("$name.env")
            !! Nil;

        my $unit = @units-for.head;

        @entries.push: %(
            name              => $name,
            complete          => $complete,
            has-model         => $has-model,
            has-config        => $has-config,
            backends          => @backends,
            preferred-backend => $preferred-backend,
            config-path       => $config-path,
            weights-dir       => ($unit<dir>  // Nil),
            weights-main      => ($unit<main> // Nil),
        );
    }

    @entries;   # the return
}

sub current-model-name() {
    return Nil unless $SYMLINK.l || $SYMLINK.e;
    try {
        my $target = $SYMLINK.resolve.absolute;
        return $target.IO.basename.subst(/\.env$/, '');
    }
    Nil;
}

sub resolve-config-path(Str $name --> IO::Path) {
    for @BACKENDS -> $be {
        my $p = $CONFIG-ROOT.add($be).add("$name.env");
        return $p if $p.e;
    }
    Nil;
}

# ---------------------------------------------------------------------------
# Display helpers
# ---------------------------------------------------------------------------
sub format-entry(%e, $current-name) {
    my $name = %e<name>;
    my $is-current = $current-name.defined && $name eq $current-name;

    if %e<complete> {
        $is-current
            ?? "★  $name   [current]"
            !! "   $name";
    } else {
        my $why = do {
            if    !%e<has-model> && !%e<has-config> { 'no model, no config' }
            elsif !%e<has-model>                    { 'missing model weights' }
            else                                    { 'missing config' }
        };
        "   $name   (incomplete – $why)";
    }
}

# ---------------------------------------------------------------------------
# App
# ---------------------------------------------------------------------------
my @entries = discover-entries();
my $current = current-model-name();

# ----- Headless listing (no TUI / no notcurses): for testing & debugging ----
if @*ARGS.grep({ $_ eq '--list' || $_ eq '--dump' || $_ eq '-l' }).elems > 0 {
    put "Discovered {@entries.elems} entries  (current: {$current // '(none)'})";
    put '-' x 72;
    for @entries -> %e {
        my $tag  = %e<complete> ?? 'COMPLETE  ' !! 'INCOMPLETE';
        my $line = $tag ~ '  ' ~ %e<name>;
        unless %e<complete> {
            my $why = !%e<has-model> && !%e<has-config> ?? 'no model, no config'
                    !! !%e<has-model>                   ?? 'missing model weights'
                    !!                                   'missing config';
            $line ~= "   ($why)";
        }
        $line ~= '   [current]' if $current.defined && %e<name> eq $current;
        put $line;
        put '            weights: ' ~ (%e<weights-dir>  // '(none)') if %e<has-model>;
        put '            config : ' ~ (%e<config-path>  // '(none)');
    }
    exit 0;
}

my @display-items = @entries.map({ format-entry($_, $current) });

my $pending-restart;   # Promise or Nil
my %pending-meta;      # remembers the entry being switched to

my $app = Selkie::App.new;

# ----- UI -----------------------------------------------------------------
my $root = Selkie::Layout::VBox.new(sizing => Sizing.flex);
$app.add-screen('main', $root);
$app.switch-screen('main');

$root.add: Selkie::Widget::Text.new(
    text   => '  LLM Model Selector  —  ↑↓ navigate · Enter select · Ctrl+Q quit',
    sizing => Sizing.fixed(1),
    style  => Selkie::Style.new(fg => 0x7AA2F7, bold => True),
);

$root.add: Selkie::Widget::Text.new(
    text   => '  ★ = currently active   (incomplete entries cannot be selected)',
    sizing => Sizing.fixed(1),
    style  => Selkie::Style.new(fg => 0x9CA0B0),
);

my $list = Selkie::Widget::ListView.new(sizing => Sizing.flex);
$list.set-items(@display-items);

my $list-border = Selkie::Widget::Border.new(
    title  => 'Available models (complete ones are selectable)',
    sizing => Sizing.flex,
);
$list-border.set-content($list);
$root.add($list-border);

my $status-row = Selkie::Layout::HBox.new(sizing => Sizing.fixed(1));
my $spinner    = Selkie::Widget::Spinner.new(
    sizing   => Sizing.fixed(2),
    interval => 0.08,
);
my $status = Selkie::Widget::Text.new(
    text   => '',
    sizing => Sizing.flex,
    style  => Selkie::Style.new(fg => 0xEEEEEE),
);
$status-row.add($spinner);
$status-row.add($status);
$root.add($status-row);

my $spinning = False;          # near the other my declarations

$app.on-frame: {
    $spinner.tick if $spinning;   # only animate while busy

    if $pending-restart.defined {
        my $p = $pending-restart;

        if $p.status ~~ Kept | Broken {
            $pending-restart = Nil;
            $spinning = False;        # ← freeze the spinner
            $spinner.frames = [' '];
            $spinner.reset;
            if $p.status ~~ Broken {
                $status.set-text("  Restart promise failed: {$p.cause}");
                $app.toast('Restart failed');
            }
            else {
                my %res = $p.result;
                my %e   = %pending-meta;

                if %res<exitcode> == 0 {
                    $status.set-text("  Switched to {%e<name>} — llm-server restarted");
                    $app.toast("Now using {%e<name>}");

                    $current = %e<name>;
                    @display-items = @entries.map({ format-entry($_, $current) });
                    $list.set-items(@display-items);
                }
                else {
                    my $err = %res<err> || %res<out> || '(no output)';
                    $status.set-text("  Symlink updated but restart failed: $err");
                    $app.toast('Restart failed – check journalctl --user');
                }
            }
        }
    }
};

# ----- Interaction --------------------------------------------------------
sub set-status(Str $msg) {
    $status.set-text("  $msg");
}

$list.on-activate.tap: -> $ {
    my $idx = $list.cursor;
    return if $idx < 0 || $idx >= @entries.elems;

    my %e = @entries[$idx];

    unless %e<complete> {
        set-status("Cannot select incomplete entry: {%e<name>}");
        $app.toast('Incomplete – missing model or config');
        return;
    }

    if $current.defined && %e<name> eq $current {
        set-status("{%e<name>} is already the active model");
        $app.toast('Already active');
        return;
    }

    my $cm = Selkie::Widget::ConfirmModal.new;
    $cm.build(
        title        => 'Switch LLM model?',
        message      => "Make «{%e<name>}» the active model\n"
                      ~ "and restart llm-server.service?\n\n"
                      ~ "Config: { resolve-config-path(%e<name>) // '(none)' }",
        yes-label    => 'Switch',
        no-label     => 'Cancel',
        width-ratio  => 0.55,
        height-ratio => 0.35,
    );

    $cm.on-result.tap: -> Bool $yes {
        $app.close-modal;
        if $yes {
            perform-switch(%e);
        } else {
            set-status('Cancelled');
        }
    };

    $app.show-modal($cm.modal);
    $app.focus($cm.no-button);
};

sub perform-switch(%e) {
    my $target = resolve-config-path(%e<name>);

    unless $target.defined {
        $status.set-text("  ERROR: no config found for {%e<name>}");
        $app.toast('Config missing');
        return;
    }

    # Update symlink
    try {
        $SYMLINK.unlink if $SYMLINK.e || $SYMLINK.l;
        $target.symlink($SYMLINK);
        CATCH {
            default {
                $status.set-text("  Failed to update symlink: $_.message()");
                $app.toast('Symlink failed');
                return;
            }
        }
    }

    # Visual feedback + background restart
    $spinner.frames = Selkie::Widget::Spinner::BRAILLE;  # restore animation frames
    $spinner.reset;
    $spinning = True;                 # ← start animating
    $status.set-text("  Restarting llm-server.service …");
    %pending-meta    = %e;
    $pending-restart = start {
        my $proc = run 'systemctl', '--user', 'restart', 'llm-server.service', :out, :err;
        %(
            exitcode => $proc.exitcode,
            err      => ($proc.err.slurp(:close) // ''),
            out      => ($proc.out.slurp(:close) // ''),
        );
    };
}

# ----- Global keybind -----------------------------------------------------
$app.on-key('ctrl+q', -> $ { $app.quit });

# ----- Start --------------------------------------------------------------
with $current {
    my $idx = @entries.first({ .<name> eq $current }, :k);
    $list.select-index($idx) if $idx.defined;
}

set-status($current.defined
    ?? "Current model: $current"
    !! 'No current model (symlink missing or broken)');

$app.focus($list);
$app.run;