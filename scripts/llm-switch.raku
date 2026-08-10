#!/usr/bin/env raku

use Data::Dump::Tree;

constant MODELS-DIR     = do { $*HOME.add(<AI LLMs models>) };
constant CONFIG-DIR     = do { $*HOME.add(<.config llm-models.d>) };
enum ModelType          <GGUF SHARDED>;

my %Models;

class MODEL {
    has ModelType       $.type;
    has Str             $.name;
    has IO::Path        $.model-path;
    has Any             $.model-MTP-path;
    has IO::Path        $.config-path;
    has Bool            $.valid-config = False;
}

# Ensure configuration directory exists upstream
CONFIG-DIR.mkdir unless CONFIG-DIR.d;

# Process only subdirectories in the models folder
for MODELS-DIR.dir.grep(*.d) -> $model-dir {
    my MODEL $model-obj = Nil;
    given classify-model-by-shape($model-dir) {
        when GGUF       { $model-obj = examine-GGUF-dir($model-dir);    }
        when SHARDED    { $model-obj = examine-SHARDED-dir($model-dir); }
        default         { die 'impossible branch';                      }
    }
    my $name            = $model-obj.name;
    %Models{$name}      = $model-obj;
}
ddt %Models;

#   TUI

# raku -e 'slurp.lines.map({ .split("#", 1)[0].trim }).grep(*.so).join(" ").put' ~/.config/llm-models.d/ornith-1.0-35b-Q8_0

sub classify-model-by-shape (IO::Path:D $dir) {
    return GGUF         if $dir.dir(test => /:i '.gguf' $/);
    return SHARDED      if $dir.add('config.json').f && $dir.dir(test => /:i '.safetensors' $/);
    die 'Cannot classify ' ~ $dir;
}

sub examine-GGUF-dir (IO::Path:D $dir --> MODEL:D) {
    my $base-target     = parse-gguf-directory($dir);
    my $mtp-dir         = $dir.dir(test => /:i ^ 'mtp' $/).first;
    my $mtp-target;
    if $mtp-dir && $mtp-dir.d {
        $mtp-target     = parse-gguf-directory($mtp-dir);
    }
    my $config-path     = CONFIG-DIR.add($dir.basename);
    my MODEL $m-obj .= new:
        :type(GGUF),
        :name($dir.basename),
        :model-path($base-target),
        :model-MTP-path($mtp-target),
        :$config-path,
        :valid-config($config-path.s ?? True !! False),
    ;
    return $m-obj;
}

sub parse-gguf-directory(IO::Path $target-dir) {
    my @raw-files = $target-dir.dir(test => /:i '.gguf' $/);
    my $primary-target;
    my @extra-shards;
    my $shard-rx = rx/ '-' (\d ** 5) '-of-' (\d ** 5) :i '.gguf' $/;
    for @raw-files -> $file {
        if $file.basename ~~ $shard-rx {
            my $current-shard = +$0;
            @extra-shards.push($file);
            
            # Shard 00001 is always the loader target for llama.cpp/llama-server
            if $current-shard == 1 {
                $primary-target = $file;
            }
        } else {
            # It's a single, standalone GGUF file
            $primary-target = $file;
        }
    }

    die 'No primary target!' if !$primary-target;
    die $primary-target ~ ' does not have the magic "GGUF" header' unless $primary-target.open(:bin).read(4).decode('ascii') eq 'GGUF';
    for @extra-shards -> $shard {
        die $shard ~ ' does not have the magic "GGUF" header' unless $shard.open(:bin).read(4).decode('ascii') eq 'GGUF';
    }
    return $primary-target;
}

sub examine-SHARDED-dir (IO::Path:D $dir --> MODEL:D) {
    my $config-path = CONFIG-DIR.add($dir.basename);
    
    # Standard security/integrity check for config layout
    die "Corrupt sharded model: $dir/config.json is missing or empty" 
        unless $dir.add('config.json').f && $dir.add('config.json').s > 0;

    my MODEL $m-obj .= new:
        :type(SHARDED),
        :name($dir.basename),
        :model-path($dir),
        :model-MTP-path(Nil),
        :$config-path,
    ;
    return $m-obj;
}
