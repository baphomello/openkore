# LATAMTranslate

For Zero Americas, the plugin can translate actor names using a local JSON
dictionary provided by the user. Add the plugin to `loadPlugins_list` and set
the following in `control/config.txt`:

```text
rozaTranslationFile C:/path/to/roza-en.json
```

The UTF-8 JSON file is an object mapping token keys to translated strings.
Generate it from CSV files already extracted from your own client data. From
the OpenKore source directory, using Perl and its standard modules:

```text
perl tools/roza-actor-dictionary.pl --lang pt --output /path/to/actors-pt.json /path/to/extracted-csvs
```

Use `--lang en`, `--lang pt` or `--lang es`; choose a different output file
for each language. Inputs may combine CSV files and directories. Directories
are searched non-recursively and their CSV files are processed in sorted order.
The tool validates all three language columns, skips missing translations and
rejects conflicting duplicate keys. It never overwrites an existing file. The
destination directory must already exist and its filesystem must support hard
links. No client data is bundled with the plugin or tool.
On Windows, Perl may not support file paths outside the active system code
page. If an input or output path cannot be opened, use an ASCII-only path;
the translated text inside the JSON remains Unicode.
An unknown token remains unchanged. Removing the setting disables this
behavior, and the ROla dictionary is never used as a fallback.
The earlier `zeroAmericasTranslationFile` setting remains supported if
`rozaTranslationFile` is not present. Run the tool as the OpenKore user, or
grant that user permission to read the generated file.

Changes to the file or setting take effect when the plugin is reloaded.
Only actor names are translated for this profile; dialog and chat hooks
continue to use their existing ROla behavior.
