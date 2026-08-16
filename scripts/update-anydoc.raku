#!/usr/bin/env raku

# update-anydoc.raku
#
# Sustainably installs / updates the anydoc CLI using a versioned layout:
#
#   ~/.local/share/tools/anydoc/<version>/     # real install (npm prefix)
#   ~/.local/share/tools/anydoc/current        # → <version>
#   ~/.local/bin/anydoc                        # → current/.../anydoc
#
# Safe to run repeatedly. Multiple agents running as the same user will see
# the same binary via ~/.local/bin (provided it is on PATH).

use v6.d;

constant $PKG          = '@firecrawl/anydoc';
constant $TOOLS_ROOT   = %*ENV<HOME>.IO.add('.local').add('share').add('tools').add('anydoc');
constant $BIN_DIR      = %*ENV<HOME>.IO.add('.local').add('bin');
constant $CURRENT_LINK = $TOOLS_ROOT.add('current');
constant $ANYDOC_LINK  = $BIN_DIR.add('anydoc');
constant $MIN_NODE     = v20;

sub MAIN(
    Bool :$force      = False,   # reinstall even if the desired version is already current
    Bool :$check-only = False,   # report status only
    Str  :$version,              # pin a specific version (e.g. "0.1.9"); default = latest
) {
    say "=== anydoc updater (versioned ~/.local layout) ===";

    ensure-node();
    $TOOLS_ROOT.mkdir unless $TOOLS_ROOT.d;
    $BIN_DIR.mkdir    unless $BIN_DIR.d;

    my $wanted  = $version // latest-version();
    my $current = current-version();

    say "Wanted  : $wanted";
    say "Current : ", $current // '(none)';

    if $check-only {
        print-status($wanted, $current);
        exit 0;
    }

    # Early exit when everything is already correct
    if !$force
       && $current.defined
       && $current eq $wanted
       && $ANYDOC_LINK.l
       && $ANYDOC_LINK.resolve.f
    {
        say "Already up-to-date.";
        print-usage();
        exit 0;
    }

    my $target-dir = $TOOLS_ROOT.add($wanted);

    if $force || !$target-dir.d {
        say "Installing $PKG@$wanted into $target-dir …";
        install-into($target-dir, $wanted);
    }
    else {
        say "Version directory already present; refreshing links.";
    }

    # current → <version>
    update-symlink($CURRENT_LINK, $target-dir);

    # ~/.local/bin/anydoc → the real binary inside current
    my $real-bin = $CURRENT_LINK.add('node_modules').add('.bin').add('anydoc');
    unless $real-bin.f {
        die "Expected binary not found after install: $real-bin";
    }
    update-symlink($ANYDOC_LINK, $real-bin);

    # Ensure the binary itself is executable
    $real-bin.chmod(0o755) if $real-bin.f;

    say "✓ anydoc $wanted is now current";
    print-usage();
}

sub ensure-node() {
    my $p = run('node', '--version', :out, :err);
    die "Node.js not found or not runnable. Install Node ≥ $MIN_NODE."
        unless $p.exitcode == 0;

    my $raw = $p.out.slurp(:close).trim;
    die "Unexpected node --version output: $raw"
        unless $raw ~~ /^ 'v' $<ver>=[\d+]**3 %'.' /;

    my $ver = Version.new(~$<ver>);
    die "Node.js $ver is too old (need ≥ $MIN_NODE)." if $ver < $MIN_NODE;
    say "Node.js : $ver";
}

sub latest-version(--> Str) {
    my $p = run('npm', 'view', $PKG, 'version', :out, :err);
    die "Failed to query npm for $PKG: {$p.err.slurp(:close)}"
        unless $p.exitcode == 0;
    $p.out.slurp(:close).trim;
}

sub current-version(--> Str) {
    return Nil unless $CURRENT_LINK.l;
    try { return $CURRENT_LINK.resolve.basename }
    return Nil;
}

sub install-into(IO::Path $dir, Str $ver) {
    $dir.mkdir unless $dir.d;

    # Clean any previous partial install of this exact version
    my $nm = $dir.add('node_modules');
    if $nm.d {
        run «rm -rf {$nm.Str}», :out, :err;   # reliable recursive remove
    }

    my @cmd = «npm install --prefix {$dir.Str} --no-fund --no-audit "$PKG@$ver"»;
    my $p = run(|@cmd, :out, :err);
    if $p.exitcode != 0 {
        note $p.err.slurp(:close);
        die "npm install of $PKG@$ver failed";
    }
}

sub update-symlink(IO::Path $link, IO::Path $target) {
    # $link   = path that should become the symlink (e.g. "current")
    # $target = what it should point to            (e.g. "0.1.9")

    say "  preparing symlink: {$link.Str}  →  {$target.Str}";

    # Remove anything that currently occupies the link path
    if $link.l || $link.f {
        say "    removing existing file/symlink";
        $link.unlink;
    }
    elsif $link.d {
        say "    removing existing directory";
        run «rm -rf {$link.Str}», :out, :err;
    }

    # Correct Raku order: target.symlink(link)
    $target.symlink($link);
    # equivalently: symlink($target, $link);

    say "    created: {$link.Str} → {$link.resolve // '(broken)'}";
}

sub print-status(Str $wanted, $current) {
    if $current.defined && $current eq $wanted {
        say "Status  : up-to-date";
    }
    else {
        say "Status  : update available (or not installed)";
    }
    say "Binary  : ", $ANYDOC_LINK.e ?? $ANYDOC_LINK.resolve !! '(missing)';
}

sub print-usage() {
    say qq:to/END/;

anydoc is available as:

  {$ANYDOC_LINK.absolute}

(provided ~/.local/bin is on your PATH — which it normally is for user sessions)

Examples:
  anydoc document.docx -o out.md
  anydoc --help

From Raku:
  my \$proc = Proc::Async.new('anydoc', \$file, '-o', \$md);
END
}
