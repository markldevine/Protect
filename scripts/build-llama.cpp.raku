#!/usr/bin/env raku
use v6.d;
use Cro::HTTP::Client;

# --- Configuration ---
my $BASE-DIR = $*HOME.add('AI/LLMs/inference/llama.cpp');
my $REPO-URL = 'https://github.com/ggerganov/llama.cpp.git';

# Optimized hardware tuning flags for AMD Strix Halo (gfx1151) on openSUSE Tumbleweed
my %BACKENDS = (
    ROCm   => [
        '-DCMAKE_BUILD_TYPE=Release',
        '-DGGML_HIP=ON',
        '-DGPU_TARGETS=gfx1151',
        '-DGGML_HIP_NO_VMM=ON',
        '-DGGML_HIP_ROCWMMA_FATTN=ON',
        # Explicitly force the preprocessor to map your custom-compiled rocWMMA headers
        '-DCMAKE_CXX_FLAGS=-I/opt/rocm/include',
        '-DCMAKE_HIP_FLAGS=-I/opt/rocm/include'
    ],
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
        for %needs-build.keys.sort -> $backend {
            build-backend($backend, $upstream-sha);
        }
    } else {
        say "\nEverything is up to date! Symlinks are pointing to the latest version.";
    }

    print-summary();
}

# --- Core Logic Functions ---

sub get-upstream-commit(--> Str:D) {
    my $client = Cro::HTTP::Client.new(
        headers => [ 'User-Agent' => 'Raku-Llama-Builder' ]
    );

    # Try fetching via Cro::HTTP from the GitHub API
    try {
        my $response = await $client.get('https://api.github.com/repos/ggerganov/llama.cpp/commits/master');
        my $json     = await $response.body;
        return $json<sha>;
    }

    # Fallback to standard git networking if API rate-limited or offline
    if $! {
        note "Notice: GitHub API query via Cro failed ($!.message). Falling back to git ls-remote...";
        my $proc = run 'git', 'ls-remote', $REPO-URL, 'HEAD', :out, :err;
        if $proc.exitcode == 0 && $proc.out.get ~~ /^(\S+)/ {
            return ~$0;
        }
        die "Error: Unable to resolve upstream HEAD commit hash.";
    }
}

sub get-local-commit($backend --> Str) {
    my $version-file = $BASE-DIR.add("builds/$backend/current/versions.txt");
    return $version-file.f ?? $version-file.slurp.trim !! Nil;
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
                printf "  %s %s\n", $b.basename, $is-active ?? "★ CURRENT" !! "";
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
