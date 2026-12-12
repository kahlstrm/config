# af-magic-customized.zsh-theme
#
# Original Author: Andy Fleming
# URL: http://andyfleming.com/
#
#
# Customized version so that the <user>@<hostname> part is part of the
# dashed separator line, making copy-paste easier.

# dashed separator size
function afmagic_dashes {
  # check either virtualenv or condaenv variables
  local python_env_dir="${VIRTUAL_ENV:-$CONDA_DEFAULT_ENV}"
  local python_env="${python_env_dir##*/}"
  # calculate the length of %n and %m
  local short_hostname="${(%):-%m}" # resolve %m to its actual value
  local userhost_length=$(( ${#USER} + ${#short_hostname} + 1 ))
  # if there is a python virtual environment and it is displayed in
  # the prompt, account for it when returning the number of dashes
  if [[ -n "$python_env" && "$PS1" = *\(${python_env}\)* ]]; then
    echo $(( COLUMNS - ${#python_env} - 3 - userhost_length ))
  elif [[ -n "$VIRTUAL_ENV_PROMPT" && "$PS1" = *${VIRTUAL_ENV_PROMPT}* ]]; then
    echo $(( COLUMNS - ${#VIRTUAL_ENV_PROMPT} - 3 - userhost_length ))
  else
    echo $(( COLUMNS - userhost_length ))
  fi
}

# primary prompt: dashed separator, user@host, directory, and vcs info
PS1="${FG[237]}\${(l.\$(afmagic_dashes)..-.)}% %n@%m%{$reset_color%}
${FG[032]}%~\$(git_prompt_info) ${FG[105]}%(!.#.»)%{$reset_color%} "
PS2="%{$fg[red]%}\ %{$reset_color%}"

# right prompt: return code and virtualenv info
RPS1="%(?..%{$fg[red]%}%? ↵%{$reset_color%})"
if (( $+functions[virtualenv_prompt_info] )); then
  RPS1+='$(virtualenv_prompt_info)'
fi

# git settings
ZSH_THEME_GIT_PROMPT_PREFIX=" ${FG[075]}(${FG[078]}"
ZSH_THEME_GIT_PROMPT_CLEAN=""
ZSH_THEME_GIT_PROMPT_DIRTY="${FG[214]}*%{$reset_color%}"
ZSH_THEME_GIT_PROMPT_SUFFIX="${FG[075]})%{$reset_color%}"

# virtualenv settings
ZSH_THEME_VIRTUALENV_PREFIX=" ${FG[075]}["
ZSH_THEME_VIRTUALENV_SUFFIX="]%{$reset_color%}"
