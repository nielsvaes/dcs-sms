package main

import (
	"flag"
	"fmt"
	"io"
	"sort"
	"strings"
	"time"
)

func init() {
	registerMeInfo("airbase", "set-coalition-by-nation", cmdInfo{
		Run:      meAirbaseSetCoalitionByNationCmd,
		Flags:    flagsOnly(meAirbaseSetCoalitionByNationFlags),
		Synopsis: "set every airfield of a nation to red, blue or neutral (one undo for the batch)",
	})
	registerMeInfo("airbase", "nations", cmdInfo{
		Run:      meAirbaseNationsCmd,
		Flags:    flagsOnly(meAirbaseNationsFlags),
		Synopsis: "group the terrain's airfields by nation, with each nation's mission coalition",
	})
}

type meAirbaseSetCoalitionByNationOpts struct {
	Sets       stringSliceFlag
	Timeout    time.Duration
	Pretty     bool
	SavedGames string
}

func meAirbaseSetCoalitionByNationFlags() (*flag.FlagSet, *meAirbaseSetCoalitionByNationOpts) {
	opts := &meAirbaseSetCoalitionByNationOpts{}
	fs := flag.NewFlagSet("me airbase set-coalition-by-nation", flag.ContinueOnError)
	fs.Var(&opts.Sets, "set", `NATION=SIDE, repeatable; SIDE is red, blue, neutral or unchanged (DCS country name, e.g. "Russia=red")`)
	fs.DurationVar(&opts.Timeout, "timeout", 30*time.Second, "wall-clock timeout")
	fs.BoolVar(&opts.Pretty, "pretty", false, "indent JSON output")
	fs.StringVar(&opts.SavedGames, "saved-games", "", "override Saved Games path")
	return fs, opts
}

// nationSetsLuaArgs turns repeated --set NATION=SIDE values into the verb's
// Lua args table `{ nations = { ["Russia"] = "red", ... } }`. Keys are sorted
// so the output is stable.
func nationSetsLuaArgs(sets []string) (string, error) {
	if len(sets) == 0 {
		return "", fmt.Errorf("--set NATION=SIDE is required")
	}
	m := map[string]string{}
	for _, s := range sets {
		i := strings.LastIndex(s, "=")
		if i <= 0 {
			return "", fmt.Errorf("--set %q: want NATION=SIDE", s)
		}
		nation := strings.TrimSpace(s[:i])
		side := strings.ToLower(strings.TrimSpace(s[i+1:]))
		if nation == "" {
			return "", fmt.Errorf("--set %q: nation is empty", s)
		}
		switch side {
		case "red", "blue", "unchanged":
		case "neutral", "neutrals":
			side = "neutrals"
		default:
			return "", fmt.Errorf("--set %q: side must be red, blue, neutral or unchanged", s)
		}
		if prev, ok := m[nation]; ok && prev != side {
			return "", fmt.Errorf("--set: %q given twice with different sides", nation)
		}
		m[nation] = side
	}
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	parts := make([]string, 0, len(keys))
	for _, k := range keys {
		parts = append(parts, fmt.Sprintf("[%s] = %s", luaQuote(k), luaQuote(m[k])))
	}
	return "{ nations = { " + strings.Join(parts, ", ") + " } }", nil
}

// meAirbaseSetCoalitionByNationCmd implements
// `dcs-sms me airbase set-coalition-by-nation --set Russia=red --set Georgia=blue`.
//
// Airfields are matched to nations by the ME-side table
// dcs_sms_me/airbase_nations.lua; airfields it does not know are never
// touched and come back under "unknown".
func meAirbaseSetCoalitionByNationCmd(args []string, stdout, stderr io.Writer) int {
	fs, opts := meAirbaseSetCoalitionByNationFlags()
	fs.SetOutput(stderr)
	if err := fs.Parse(args); err != nil {
		return 2
	}
	luaArgs, err := nationSetsLuaArgs(opts.Sets)
	if err != nil {
		fmt.Fprintln(stderr, "dcs-sms me airbase set-coalition-by-nation:", err)
		return 2
	}
	resp, exitCode := runMeVerb("airbase_set_coalition_by_nation", luaArgs, opts.Timeout, opts.SavedGames, stderr)
	if exitCode != 0 {
		return exitCode
	}
	return emitMeResponse(resp, opts.Pretty, stdout)
}

type meAirbaseNationsOpts struct {
	Timeout    time.Duration
	Pretty     bool
	SavedGames string
}

func meAirbaseNationsFlags() (*flag.FlagSet, *meAirbaseNationsOpts) {
	opts := &meAirbaseNationsOpts{}
	fs := flag.NewFlagSet("me airbase nations", flag.ContinueOnError)
	fs.DurationVar(&opts.Timeout, "timeout", 30*time.Second, "wall-clock timeout")
	fs.BoolVar(&opts.Pretty, "pretty", false, "indent JSON output")
	fs.StringVar(&opts.SavedGames, "saved-games", "", "override Saved Games path")
	return fs, opts
}

// meAirbaseNationsCmd implements `dcs-sms me airbase nations`.
func meAirbaseNationsCmd(args []string, stdout, stderr io.Writer) int {
	fs, opts := meAirbaseNationsFlags()
	fs.SetOutput(stderr)
	if err := fs.Parse(args); err != nil {
		return 2
	}
	if fs.NArg() > 0 {
		fmt.Fprintln(stderr, "dcs-sms me airbase nations: takes no positional arguments")
		return 2
	}
	resp, exitCode := runMeVerb("airbase_nations", "{}", opts.Timeout, opts.SavedGames, stderr)
	if exitCode != 0 {
		return exitCode
	}
	return emitMeResponse(resp, opts.Pretty, stdout)
}
