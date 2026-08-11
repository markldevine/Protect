#!/usr/bin/env raku
#
# model-select.raku — Selkie TUI for choosing the active local LLM.
#
# Discovers GGUF models under ~/AI/LLMs/models/ and matching .env configs
# under ~/.config/llm-models.d/{Vulkan,ROCm}/.
#
# - Complete (model + at least one config) entries are selectable.
# - Incomplete entries appear marked and are non-selectable.
# - The currently active model (via the llm-model.env symlink) is shown with ★.
# - Selecting a complete model asks for confirmation, then updates the
#   symlink and restarts llm-server.service (with a live spinner).
#
# Ctrl+Q quits.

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
# Discovery helpers
# ---------------------------------------------------------------------------
sub model-dirs() {
    return () unless $MODELS-ROOT.d;
    $MODELS-ROOT.dir
        .grep({ .d && .dir.grep(*.extension eq 'gguf').elems > 0 })
        .map(*.basename)
        .Array;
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
    my %model-present = model-dirs().map({ $_ => True }).Hash;
    my %configs;   # name => list of backends that have a config

    for @BACKENDS -> $be {
        for config-files($be) -> $name {
            %configs{$name}.push($be);
        }
    }

    my @names = (%model-present.keys ∪ %configs.keys).keys.sort;
    my @entries;

    for @names -> $name {
        my $has-model  = %model-present{$name} // False;
        my @backends   = %configs{$name} // [];
        my $has-config = @backends.elems > 0;
        my $complete   = $has-model && $has-config;

        # Prefer Vulkan when both exist – must be a single Str
        my $preferred-backend = @backends.first({ $_ eq 'Vulkan' })
                             // @backends.head
                             // Nil;

        my $config-path = $preferred-backend.defined
            ?? $CONFIG-ROOT.add($preferred-backend).add("$name.env")
            !! Nil;

        @entries.push: %(
            name              => $name,
            complete          => $complete,
            has-model         => $has-model,
            has-config        => $has-config,
            backends          => @backends,
            preferred-backend => $preferred-backend,
            config-path       => $config-path,
        );
    }

    @entries;   # ← the missing return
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
my $app = Selkie::App.new;

my @entries       = discover-entries();
my $current       = current-model-name();
my @display-items = @entries.map({ format-entry($_, $current) });

my $pending-restart;   # Promise or Nil
my %pending-meta;      # remembers the entry being switched to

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
