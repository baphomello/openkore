# LATAMTranslate

For Zero Americas, the plugin can translate actor names using a local JSON
dictionary provided by the user. Add the plugin to `loadPlugins_list` and set
the following in `control/config.txt`:

```text
rozaTranslationFile C:/path/to/roza-en.json
```

The UTF-8 JSON file is an object mapping token keys to translated strings.
Generate it from the appropriate locale of your own client data. Choose a
separate file for each language; no Zero Americas data is bundled with the
plugin. An unknown token remains unchanged. Removing the setting disables
this behavior, and the ROla dictionary is never used as a fallback.
The earlier `zeroAmericasTranslationFile` setting remains supported if
`rozaTranslationFile` is not present.

Changes to the file or setting take effect when the plugin is reloaded.
Only actor names are translated for this profile; dialog and chat hooks
continue to use their existing ROla behavior.
