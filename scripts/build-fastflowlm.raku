#!/usr/bin/env raku
use v6.d;
use Cro::HTTP::Client;

# --- Configuration ---
my $BASE-DIR       = $*HOME.add('AI/LLMs/inference/FastFlowLM');
my $INSTALL-PREFIX = '/opt/fastflowlm';          # change if you prefer $HOME/.local
my $GITHUB-API     = 'https://api.github.com/repos/ROCm/FastFlowLM/releases/latest';
my $USER-AGENT     = 'Raku-FastFlowLM-Builder';
my $SERVICE        = 'flm-embed.service';        # user-level unit managed across the update

sub MAIN(
    Bool :$force     = False,        # rebuild even if local version == latest
    Bool :$no-service = False,       # never touch flm-embed.service (build + symlinks only)
    Str  :$service   = $SERVICE,     # override the unit name to manage
) {
    say "Checking upstream FastFlowLM release...";
    my %release = get-latest-release();
    my $tag     = %release<tag>;
    my $asset   = %release<asset>;          # download URL
    my $name    = %release<name>;           # asset filename

    say "Latest release : $tag";
    say "Asset          : $name\n";

    my $local = get-local-ref();
    say "Local ref      : { $local // 'None (no builds found)' }";

    # (1) Does a build need to happen?
    my $needs-build = $force || !$local || $local ne $tag;
    unless $needs-build {
        say "\nFastFlowLM is up to date ($tag). Nothing to do.";
        print-summary();
        return;
    }

    say "\nUpdate required -> $tag.";

    # (2) A build is indicated. Plan: stop -> build -> symlinks -> start.
    # We only touch the service if we're managing it AND it is currently running.
    my $manage-service = !$no-service && svc-running($service);
    my $interactive    = is-interactive();

    # Build the human-readable plan (service steps only appear when we manage the service).
    my @plan = @;
    if $manage-service {
        @plan.push("stop $service");
    }
    @plan.push("build: download + extract + install to $INSTALL-PREFIX");
    @plan.push("adjust symbolic links (current -> new build, launchers)");
    if $manage-service {
        @plan.push("start $service");
    }

    say "\nPlanned actions:";
    my $i = 0;
    for @plan -> $step { say "  {++$i}. $step"; }

    if $interactive {
        # (2a) Interactive: require explicit approval before touching the running service.
        say '';
        say "This will { $manage-service ?? 'stop ' ~ $service ~ ', rebuild and restart it.' !! 'rebuild FastFlowLM (service not managed this run).' }";
        printf "Proceed? [y/N]: ";
        my $ans = $*IN.get;
        # $ans is already lowercased via .lc, so no case flag is needed on the regex.
        unless $ans && $ans.trim.lc ~~ /^ y | yes $/ {
            say "Aborted by user. No changes made.";
            print-summary();
            return;
        }
    } else {
        # (2b) Non-interactive (pipe / cron): proceed automatically.
        say '\nNon-interactive (pipe/cron): proceeding automatically.';
    }

    my $was-running = $manage-service;
    if $was-running {
        say "\n-> Stopping $service (frees the NPU + releases the running binary)...";
        svc-stop($service);
    }

    # Build + install + symlink adjustment. Returns True on success, False on any failure.
    my $ok = install-release($tag, $asset, $name);

    if $ok {
        if $was-running {
            say "-> Starting $service on the new version...";
            svc-start($service);
            svc-verify($service);
        }
    } else {
        note "-> [ERROR] Build failed.";
        if $was-running {
            note "-> Restarting $service on the previous (still-on-disk) version so it is not left down.";
            svc-start($service);
            svc-verify($service);
        }
        note "-> Re-run to retry.";
        print-summary();
        die "FastFlowLM $tag build failed";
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

# --- Service management (user-level systemd unit) ---
sub is-interactive(--> Bool) {
    # $*IN.t is Raku's idiom for "is stdin a terminal".
    # True for a real TTY; False under pipe / cron / file-redirect.
    return $*IN.t;
}

sub svc-running(Str $name, --> Bool) {
    return run('systemctl', '--user', 'is-active', '--quiet', $name, :out, :err).exitcode == 0;
}

sub svc-stop(Str $name) {
    my $r = run 'systemctl', '--user', 'stop', $name, :out, :err;
    if $r.exitcode != 0 {
        note "   [warn] systemctl --user stop $name exited {$r.exitcode}";
    }
}

sub svc-start(Str $name) {
    my $r = run 'systemctl', '--user', 'start', $name, :out, :err;
    if $r.exitcode != 0 {
        note "   [ERROR] systemctl --user start $name exited {$r.exitcode}";
    }
}

sub svc-verify(Str $name) {
    my $active = run('systemctl', '--user', 'is-active', '--quiet', $name, :out, :err).exitcode == 0;
    say "   $name is { $active ?? 'active' !! 'NOT active' }.";
}

sub install-release($tag, $url, $filename, --> Bool) {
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
        return False;
    }

    # 2. Extract
    say " -> Extracting...";
    my $extract-dir = $target-dir.add('extracted');
    $extract-dir.mkdir;

    my $extract-cmd;
    given $filename {
        when /:i \.tar\.gz$ | \.tgz$/ { $extract-cmd = ['tar', '-xzf', $archive.absolute, '-C', $extract-dir.absolute]; }
        when /:i \.tar\.xz$/          { $extract-cmd = ['tar', '-xJf', $archive.absolute, '-C', $extract-dir.absolute]; }
        when /:i \.zip$/              { $extract-cmd = ['unzip', '-q',  $archive.absolute, '-d', $extract-dir.absolute]; }
        default { die "Unsupported archive type: $filename"; }
    }
    my $ex = run |$extract-cmd, :out, :err;
    unless $ex.exitcode == 0 {
        note " -> [ERROR] Extract failed (exit {$ex.exitcode}).";
        return False;
    }

    # 3. Locate the actual payload (handle nested single directory)
    my @top = $extract-dir.dir;
    my $payload = (@top.elems == 1 && @top[0].d) ?? @top[0] !! $extract-dir;

    # 4. Write version metadata
    $target-dir.add('versions.txt').spurt($tag);

    # 5. Install into the chosen prefix (rsync replaces files via rename -> safe for running procs)
    say " -> Installing to $INSTALL-PREFIX ...";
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
        return False;
    }

    # 6. Update symlinks
    update-symlinks($build-name);
    return True;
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
