# `dcs-sms me airbase set-coalition-by-nation`

[← CLI reference index](README.md)

set every airfield of a nation to red, blue or neutral (one undo for the batch)

## Usage

```
dcs-sms me airbase set-coalition-by-nation [flags]
```

## Flags

| Name | Type | Default | Description |
|---|---|---|---|
| `--pretty` | bool | `false` | indent JSON output |
| `--saved-games` | string | `""` | override Saved Games path |
| `--set` | string (repeatable) | `""` | NATION=SIDE, repeatable; SIDE is red, blue, neutral or unchanged (DCS country name, e.g. "Russia=red") |
| `--timeout` | duration | `30s` | wall-clock timeout |

---

[← CLI reference index](README.md)
