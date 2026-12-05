# Sample .bashrc for SUSE Linux
# Copyright (c) SUSE Software Solutions Germany GmbH

# There are 3 different types of shells in bash: the login shell, normal shell
# and interactive shell. Login shells read ~/.profile and interactive shells
# read ~/.bashrc; in our setup, /etc/profile sources ~/.bashrc - thus all
# settings made here will also take effect in a login shell.
#
# NOTE: It is recommended to make language settings in ~/.profile rather than
# here, since multilingual X sessions would not work properly if LANG is over-
# ridden in every subshell.

test -s ~/.bash_aliases && . ~/.bash_aliases || true

set -o vi

PROMPT_COMMAND='printf "\033]0;%s@%s:%s %s\007" "$USER" "${HOSTNAME%%.*}" "${PWD/#$HOME/~}" "$(date +%H:%M:%S)"'

PS1='\[\e[38;5;28m\]\u@\h:\w> \[\e[0m\]'

#   rakubrew
export RAKUBREW_HOME=/opt/rakubrew
eval "$(/opt/rakubrew/bin/rakubrew init Bash)"

EDITOR=vim

export PATH=${PATH}:~/.local/bin
