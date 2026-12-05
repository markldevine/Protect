#!/usr/bin/env raku
use v6.d;
use Cro::HTTP::Client;

# --- Configuration ---
my $BASE-DIR       = $*HOME.add('AI/LLMs/inference/FastFlowLM');
my $INSTALL-PREFIX = '/opt/fastflowlm';          # change if you prefer $HOME/.local
my $GITHUB-API     = 'https://api.github.com/repos/ROCm/FastFlowLM/releases/latest';
my $USER-AGENT     = 'Raku-FastFlowLM-Builder';

sub MAIN(Bool :$force = False) {
    say "Checking upstream FastFlowLM release...";
    my %release = get-latest-release();
    my $tag     = %release<tag>;
    my $asset   = %release<asset>;          # download URL
    my $name    = %release<name>;           # asset filename

    say "Latest release : $tag";
    say "Asset          : $name\n";

    my $local = get-local-ref();
    say "Local ref      : { $local // 'None (no builds found)' }";

    if $force || !$local || $local ne $tag {
        say "\nUpdate required. Starting install pipeline...";
        install-release($tag, $asset, $name);
    } else {
        say "\nFastFlowLM is up to date ($tag).";
    }
    print-summary();
}

# --- Core Logic ---
sub get-latest-release(--> Hash) {
    my $client = Cro::HTTP::Client.new(
        headers => [ 'User-Agent' => $USER-AGENT ]
    );

    my $response = await $client.get($GITHUB-API);
    my $json     = await $response.body;

    my $tag = $json<tag_name> // die "No tag_name in release JSON";

    # Prefer a generic Linux x86_64 tarball / portable archive
    my @assets = $json<assets>.List;
    my $chosen = @assets.first({
        my $n = .<name>.lc;
        ($n.contains('linux') || $n.contains('portable') || $n.contains('x86_64') || $n.contains('amd64'))
        && ($n.ends-with('.tar.gz') || $n.ends-with('.tgz') || $n.ends-with('.tar.xz') || $n.ends-with('.zip'))
        && !$n.contains('deb') && !$n.contains('rpm') && !$n.contains('windows') && !$n.contains('macos')
    });

    # Fallback: any non-Windows/non-macOS archive
    $chosen //= @assets.first({
        my $n = .<name>.lc;
        ($n.ends-with('.tar.gz') || $n.ends-with('.tgz') || $n.ends-with('.tar.xz') || $n.ends-with('.zip'))
        && !$n.contains('windows') && !$n.contains('macos') && !$n.contains('deb') && !$n.contains('rpm')
    });

    die "No suitable Linux archive found in release $tag" unless $chosen;

    return {
        tag   => $tag,
        asset => $chosen<browser_download_url>,
        name  => $chosen<name>,
    };
}

sub get-local-ref(--> Str) {
    my $version-file = $BASE-DIR.add('builds/current/versions.txt');
    return $version-file.f ?? $version-file.slurp.trim !! Nil;
}

sub install-release($tag, $url, $filename) {
    my $dt = DateTime.now;
    my $timestamp = sprintf("%04d%02d%02d%02d%02d",
        $dt.year, $dt.month, $dt.day, $dt.hour, $dt.minute);
    my $build-name = "FastFlowLM_{$timestamp}";
    my $target-dir = $BASE-DIR.add("builds/$build-name");
    $target-dir.mkdir;

    say "\n=== Installing FastFlowLM $tag ($build-name) ===";

    # 1. Download
    my $archive = $target-dir.add($filename);
    say " -> Downloading $filename ...";
    my $dl = run 'curl', '-L', '--fail', '-o', $archive.absolute, $url, :out, :err;
    unless $dl.exitcode == 0 {
        note " -> [ERROR] Download failed.";
        return;
    }

    # 2. Extract
    say " -> Extracting...";
    my $extract-dir = $target-dir.add('extracted');
    $extract-dir.mkdir;

    given $filename {
        when /:i \.tar\.gz$ | \.tgz$/ {
            run 'tar', '-xzf', $archive.absolute, '-C', $extract-dir.absolute;
        }
        when /:i \.tar\.xz$/ {
            run 'tar', '-xJf', $archive.absolute, '-C', $extract-dir.absolute;
        }
        when /:i \.zip$/ {
            run 'unzip', '-q', $archive.absolute, '-d', $extract-dir.absolute;
        }
        default {
            die "Unsupported archive type: $filename";
        }
    }

    # 3. Locate the actual payload (handle nested single directory)
    my @top = $extract-dir.dir;
    my $payload = (@top.elems == 1 && @top[0].d) ?? @top[0] !! $extract-dir;

    # 4. Write version metadata
    $target-dir.add('versions.txt').spurt($tag);

    # 5. Install into the chosen prefix
    say " -> Installing to $INSTALL-PREFIX ...";
    # Prefer rsync if available, otherwise cp -a
    my $install-ok = False;
    if run('which', 'rsync', :out, :err).exitcode == 0 {
        my $rs = run 'sudo', 'rsync', '-a', '--delete',
                     $payload.absolute ~ '/',
                     $INSTALL-PREFIX ~ '/', :out, :err;
        $install-ok = $rs.exitcode == 0;
    } else {
        run 'sudo', 'mkdir', '-p', $INSTALL-PREFIX;
        my $cp = run 'sudo', 'cp', '-a', $payload.absolute ~ '/.', $INSTALL-PREFIX, :out, :err;
        $install-ok = $cp.exitcode == 0;
    }

    unless $install-ok {
        note " -> [ERROR] Install to $INSTALL-PREFIX failed.";
        return;
    }

    # 6. Update symlinks
    update-symlinks($build-name);
    say " -> [SUCCESS] FastFlowLM $tag installed.";
}

sub force-symlink($target-str, IO::Path $link-path) {
    if $link-path.l || $link-path.e {
        $link-path.unlink;
    }
    $link-path.parent.mkdir;
    symlink($target-str, $link-path.absolute.Str);
}

sub update-symlinks($build-name) {
    my $builds-dir = $BASE-DIR.add('builds');
    force-symlink($builds-dir.add($build-name).absolute.Str, $builds-dir.add('current'));

    # Always install a known-good launcher (avoids upstream multiarch loop + symlink traps).
    # q:to is NON-interpolating -> the bash body passes through verbatim, so the bash
    # needs no escaping at all (real $, single braces). This is what broke the compiler
    # before: the old code used the interpolating qq:to and hand-escaped \$ / \$\{\{...\}\}.
    my $launcher = "$INSTALL-PREFIX/flm";
    $launcher.IO.spurt(q:to/LAUNCHER/);
    #!/bin/bash
    SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
    export LD_LIBRARY_PATH="$SCRIPT_DIR/lib:${LD_LIBRARY_PATH:-}"
    export XILINX_XRT="$SCRIPT_DIR"
    exec "$SCRIPT_DIR/flm-real" "$@"
    LAUNCHER
    run 'sudo', 'chmod', '755', $launcher;

    # Stable user-facing command (real file, not a symlink into the prefix)
    my $user-flm = $BASE-DIR.add('flm');
    $user-flm.unlink if $user-flm.e || $user-flm.l;
    $user-flm.spurt(qq:to/USERWRAP/);
    #!/bin/bash
    exec $INSTALL-PREFIX/flm "\$@"
    USERWRAP
    $user-flm.chmod(0o755);
}

sub print-summary() {
    say "\n" ~ "=" x 50;
    say " FASTFLOWLM RELEASES SUMMARY";
    say "=" x 50;
    my $builds-dir = $BASE-DIR.add('builds');
    my $current = $builds-dir.add('current');
    if $builds-dir.d {
        my @builds = $builds-dir.dir.grep({ .d && .basename ~~ /^FastFlowLM_/ }).sort({ .basename });
        for @builds -> $b {
            my $is-active = ($current.e || $current.l) && ($b.resolve.absolute eq $current.resolve.absolute);
            printf " %s %s\n", $b.basename, $is-active ?? "★ CURRENT" !! "";
        }
    } else {
        say " No builds found.";
    }
    say "\nStable binary : ", $BASE-DIR.add('flm').absolute;
    say "Install prefix: $INSTALL-PREFIX";
    say "=" x 50;
}
