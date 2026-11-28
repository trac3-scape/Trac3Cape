# Trac3Cape Recipe Packs

## Built-in recipes

The app ships with 16 device-adaptive recipes from `src/RecipePacks/`. The generated archive is `output/Trac3Cape-recipe-packs.zip`.

A pack contains a schema version, display name, module ID, recipe ID, and warning:

```json
{
  "schemaVersion": 2,
  "name": "Tap to Wake",
  "module": "lockscreen",
  "recipeID": "tap-wake",
  "warning": "Requires a compatible touch controller."
}
```

The recipe ID must exist in `src/recipes.json`. Packs do not contain arbitrary executable code.

## Safety model

Before applying a recipe, Trac3Cape reads the live MobileGestalt file, preserves unrelated keys, and calculates SHA-256 values for the source and replacement. Access and source data are checked again immediately before writing. Every write is read back and compared with the requested values.

Warnings mean that the effect has not been proven on the current device. A successful write is not proof of hardware support.

## Custom v1 packages

A custom package targets existing files and must include exact device and build constraints when needed:

```json
{
  "schemaVersion": 1,
  "name": "Package name",
  "module": "passtheme",
  "models": ["iPhone14,7"],
  "builds": ["24B115"],
  "operations": [
    {
      "container": "/var/mobile/Containers/Data/Application/UUID",
      "path": "Library/existing-file",
      "expectedSHA256": "64-character SHA-256",
      "dataBase64": "BASE64_REPLACEMENT"
    }
  ]
}
```

The file, container, build, SHA-256, and replacement bytes must come from a real accessible target. Absolute paths, `..`, duplicate targets, symlink escapes, and missing hashes are rejected.

Limits: 32 operations, 8 MB per file, 20 MB of replacements, 20 MB of backups, and 30 MB per imported JSON.

Original files and receipts are stored under `Documents/Backups/<UUID>/`. The original MobileGestalt copy is stored separately as `Documents/OriginalGestalt.plist`.

