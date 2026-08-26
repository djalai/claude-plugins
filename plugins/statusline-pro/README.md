# statusline-pro

Statusline Claude Code : quotas de contexte, fenêtres 5h/7j du compte, coûts et
tokens (jour, 7j glissants) via [ccusage](https://github.com/ryoppippi/ccusage).

## Dépendances

- `jq`
- `git`
- `ccusage` (`npm i -g ccusage` ou binaire dans `$PATH`) — dégradé gracieux si absent

## Activation

À vérifier au moment de l'installation : si `/plugin install` n'applique pas
automatiquement le réglage `statusLine`, l'ajouter manuellement dans
`~/.claude/settings.json` :

```json
{
  "statusLine": {
    "type": "command",
    "command": "bash ${CLAUDE_PLUGIN_ROOT}/scripts/statusline-command.sh"
  }
}
```

`NO_COLOR=1` désactive les couleurs ANSI si le terminal ne les supporte pas.
