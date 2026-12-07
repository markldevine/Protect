#!/usr/bin/env raku
use v6.d;

# Successor to build-llama.cpp.raku (original left untouched).
# Change: the Cro::HTTP::Client GitHub API attempt is removed — it failed
# consistently on this host. `git ls-remote` is now the primary (and only)
# upstream-commit lookup. All build/symlink logic is unchanged.
#
# Addition: when a rebuild is triggered, a blobless git mirror
# (.upstream-mirror.git) is refreshed and `git log --oneline <local>..<upstream>`
# lists each change since the last build, so the rebuild reason is visible
# before compiling starts.
#
# Fix: release-summary lines run through trim-trailing, so inactive builds
# no longer carry a trailing space.

# --- Configuration ---
my $BASE-DIR = $*HOME.add('AI/LLMs/inference/llama.cpp');
my $REPO-URL = 'https://github.com/ggerganov/llama.cpp.git';
my $MIRROR-DIR  = $BASE-DIR.add('.upstream-mirror.git');
my $MAX-CHANGES = 25;  # cap on displayed change-summary lines (full list: compare URL)

# Hardware tuning flags for AMD Strix Halo (gfx1151) on openSUSE Tumbleweed
my %BACKENDS = (
    Vulkan => [
        '-DCMAKE_BUILD_TYPE=Release',
        '-DGGML_VULKAN=ON'
    ]
);

sub MAIN() {
    say "Checking upstream llama.cpp repository status...";
    my $upstream-sha = get-upstream-commit();
    say "Upstream HEAD SHA: $upstream-sha\n";

    my %needs-build;
    for %BACKENDS.keys.sort -> $backend {
        my $local-sha = get-local-commit($backend);
        say "[$backend] Local SHA: { $local-sha // 'None (No builds found)' }";

        if !$local-sha || $local-sha ne $upstream-sha {
            %needs-build{$backend} = True;
        }
    }

    if %needs-build {
        say "\nNew updates or missing builds detected. Kicking off build pipeline...";
        my $mirror-ready = ensure-mirror();
        for %needs-build.keys.sort -> $backend {
            my $local-sha = get-local-commit($backend);
            if !$local-sha {
                note "  (No prior build recorded for [$backend] — no comparison available.)";
            } elsif $mirror-ready {
                announce-changes($local-sha, $upstream-sha);
            }
            build-backend($backend, $upstream-sha);
        }
    } else {
        say "\nEverything is up to date! Symlinks are pointing to the latest version.";
    }

    print-summary();
}

# --- Core Logic Functions ---

sub get-upstream-commit(--> Str:D) {
    my $proc = run 'git', 'ls-remote', $REPO-URL, 'HEAD', :out, :err;

    if $proc.exitcode == 0 {
        my $line = $proc.out.get;
        if $line.defined && $line ~~ /^(\S+)/ {
            return ~$0;
        }
    }

    my $err-text = ($proc.err.get // '').trim;
    note "Notice: git ls-remote failed (exitcode {$proc.exitcode})" ~ ($err-text ?? ": $err-text" !! ".");
    die "Error: Unable to resolve upstream HEAD commit hash.";
}

sub get-local-commit($backend --> Str) {
    my $version-file = $BASE-DIR.add("builds/$backend/current/versions.txt");
    return $version-file.f ?? $version-file.slurp.trim !! Nil;
}

sub ensure-mirror() {
    unless $MIRROR-DIR.d {
        say "\n -> Bootstrapping upstream mirror at $MIRROR-DIR (one-time, blobless)...";
        $MIRROR-DIR.parent.mkdir;
        my $init = run 'git', 'init', '--bare', '--quiet', $MIRROR-DIR.absolute, :out, :err;
        unless $init.exitcode == 0 {
            my $detail = $init.err.slurp.trim;
            my $why = $detail ?? " ($detail)" !! '';
            note "Notice: Could not initialize upstream mirror$why — change summaries disabled this run.";
            return False;
        }
        my $add = run 'git', '-C', $MIRROR-DIR.absolute, 'remote', 'add', 'origin', $REPO-URL, :out, :err;
        unless $add.exitcode == 0 {
            my $detail = $add.err.slurp.trim;
            my $why = $detail ?? " ($detail)" !! '';
            note "Notice: Could not add remote to mirror$why — change summaries disabled this run.";
            return False;
        }
    }

    my $fetch = run 'git', '-C', $MIRROR-DIR.absolute, 'fetch', '--quiet', '--filter=blob:none', 'origin', 'HEAD', :out, :err;
    unless $fetch.exitcode == 0 {
        # Retry without filter in case the transport rejected the partial-clone filter
        $fetch = run 'git', '-C', $MIRROR-DIR.absolute, 'fetch', '--quiet', 'origin', 'HEAD', :out, :err;
    }
    unless $fetch.exitcode == 0 {
        my $detail = $fetch.err.slurp.trim;
        my $why = $detail ?? " ($detail)" !! '';
        note "Notice: Upstream mirror fetch failed$why — change summaries disabled this run.";
        return False;
    }
    return True;
}

sub announce-changes(Str $old-sha, Str $new-sha) {
    # Both endpoints must exist in the mirror before a range log makes sense
    for $old-sha, $new-sha -> $sha {
        my $spec = $sha ~ '^{commit}';  # single quotes: '{...}' would be interpolated as a code block
        my $chk = run 'git', '-C', $MIRROR-DIR.absolute, 'cat-file', '-e', $spec, :out, :err;
        unless $chk.exitcode == 0 {
            note "  (Cannot summarize changes: commit { $sha.substr(0, 7) } not present in upstream mirror.)";
            return;
        }
    }

    my $range = $old-sha ~ '..' ~ $new-sha;
    my $log = run 'git', '-C', $MIRROR-DIR.absolute, 'log', '--oneline', '--no-decorate', $range, :out, :err;
    unless $log.exitcode == 0 {
        my $detail = $log.err.slurp.trim;
        my $why = $detail ?? ": $detail" !! '.';
        note "  (Could not read change list$why)";
        return;
    }

    my @lines = $log.out.lines.grep({ .chars });
    my $count = @lines.elems;
    my $so = $old-sha.substr(0, 7);
    my $sn = $new-sha.substr(0, 7);

    if $count == 0 {
        say "\nNo upstream commits between $so and $sn (histories may have diverged).";
        return;
    }

    my $range-short = $so ~ '..' ~ $sn;
    my $plural = $count == 1 ?? '' !! 's';
    say "\nChanges since your last build ($range-short, $count commit$plural):";
    for @lines.head($MAX-CHANGES) -> $line {
        say "  - $line";
    }
    if $count > $MAX-CHANGES {
        my $more = $count - $MAX-CHANGES;
        my $more-plural = $more == 1 ?? '' !! 's';
        say "  ... and $more more commit$more-plural.";
    }
    my $compare-url = $REPO-URL.subst(/\.git$/, '') ~ "/compare/" ~ $so ~ "..." ~ $sn;
    say "  Full list: $compare-url";
}

sub build-backend($backend, $sha) {
    my $dt        = DateTime.now;
    my $timestamp = sprintf("%04d%02d%02d%02d%02d", $dt.year, $dt.month, $dt.day, $dt.hour, $dt.minute);

    my $build-name = "llama.cpp_{$backend}_{$timestamp}";
    my $target-dir = $BASE-DIR.add("builds/$backend/$build-name");

    say "\n=== Building $backend ($build-name) ===";
    $target-dir.mkdir;

    # 1. Clone fresh snapshot
    say " -> Cloning repository...";
    my $clone-proc = run 'git', 'clone', $REPO-URL, $target-dir.absolute, :out, :err;
    unless $clone-proc.exitcode == 0 {
        note " -> [ERROR] Git clone failed. Skipping $backend.";
        return;
    }

    # Write immutable build metadata
    $target-dir.add('versions.txt').spurt($sha);

    # 2. Prepare Build Files
    my $build-dir = $target-dir.add('build');
    $build-dir.mkdir;

    my $log-file = $target-dir.add('build.log');
    my $log-fh   = $log-file.open(:w);

    # 3. Compile
    say " -> Configuring and compiling with CMake (Logging to build.log)...";
    my @flags = |%BACKENDS{$backend};

    my $conf-proc = run 'cmake', '-B', $build-dir.absolute, '-S', $target-dir.absolute, |@flags, :out($log-fh), :err($log-fh);

    if $conf-proc.exitcode == 0 {
        my $build-proc = run 'cmake', '--build', $build-dir.absolute, '--config', 'Release', '-j', :out($log-fh), :err($log-fh);
        $log-fh.close;

        if $build-proc.exitcode == 0 {
            say " -> [SUCCESS] Build complete. Updating environment targets.";
            update-symlinks($backend, $build-name);
        } else {
            note " -> [ERROR] Compilation failed. See $log-file";
        }
    } else {
        $log-fh.close;
        note " -> [ERROR] CMake configuration failed. See $log-file";
    }
}

sub force-symlink($target-str, IO::Path $link-path) {
    if $link-path.l || $link-path.e {
        $link-path.unlink;
    }
    $link-path.parent.mkdir;
    # Enforce strict OS level absolute targeting
    symlink($target-str, $link-path.absolute.Str);
}

sub update-symlinks($backend, $build-name) {
    my $builds-dir  = $BASE-DIR.add("builds/$backend");
    my $backend-dir = $BASE-DIR.add($backend);

    # 1. builds/$backend/current -> Full absolute path to active timestamp folder
    force-symlink($builds-dir.add($build-name).absolute.Str, $builds-dir.add("current"));

    # 2. $backend/current -> Full absolute path to builds/$backend/current
    force-symlink($builds-dir.add("current").absolute.Str, $backend-dir.add("current"));

    # 3. $backend/llama-server -> Full absolute path to actual compiled server binary
    force-symlink($builds-dir.add("current/build/bin/llama-server").absolute.Str, $backend-dir.add("llama-server"));
}

sub print-summary() {
    say "\n" ~ "=" x 50;
    say "             LLAMA.CPP RELEASES SUMMARY";
    say "=" x 50;

    for %BACKENDS.keys.sort -> $backend {
        say "\n[$backend Accelerator Builds]";
        my $builds-dir   = $BASE-DIR.add("builds/$backend");
        my $current-link = $builds-dir.add("current");

        if $builds-dir.d {
            my @builds = $builds-dir.dir.grep({ .d && .basename ~~ /^llama\.cpp_/ }).sort({ .basename });

            for @builds -> $b {
                my $is-active = ($current-link.e || $current-link.l) && ($b.resolve.absolute eq $current-link.resolve.absolute);
                say sprintf("  %s %s", $b.basename, $is-active ?? "★ CURRENT" !! "").trim-trailing;
            }
        } else {
            say "  No builds found.";
        }
    }
    say "\n" ~ "-" x 50;
    say "Maintenance Reminder: To purge unneeded historical snapshots,";
    say "simply delete their respective folder inside 'builds/<backend>/'.";
    say "=" x 50;
}
