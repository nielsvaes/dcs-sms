package main

import "testing"

func TestNationSetsLuaArgs(t *testing.T) {
	got, err := nationSetsLuaArgs([]string{"Russia=red", "Georgia=Neutral", "Abkhazia=unchanged", "Russia=RED"})
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	want := `{ nations = { ["Abkhazia"] = "unchanged", ["Georgia"] = "neutrals", ["Russia"] = "red" } }`
	if got != want {
		t.Errorf("got  %s\nwant %s", got, want)
	}
	got, err = nationSetsLuaArgs([]string{"Bosnia and Herzegovina = blue"})
	if err != nil || got != `{ nations = { ["Bosnia and Herzegovina"] = "blue" } }` {
		t.Errorf("spaces: got %q, %v", got, err)
	}
}

func TestMeAirbaseSetCoalitionByNationCmd_FailModes(t *testing.T) {
	cases := []setterCase{
		{"no set", []string{}, "--set NATION=SIDE is required"},
		{"no equals", []string{"--set", "Russia"}, "want NATION=SIDE"},
		{"empty nation", []string{"--set", "=red"}, "want NATION=SIDE"},
		{"bad side", []string{"--set", "Russia=purple"}, "side must be red, blue, neutral or unchanged"},
		{"conflict", []string{"--set", "Russia=red", "--set", "Russia=blue"}, "given twice"},
		{"bad flag", []string{"--nope"}, "flag provided but not defined"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) { runFailCase(t, meAirbaseSetCoalitionByNationCmd, c) })
	}
}

func TestMeAirbaseNationsCmd_FailModes(t *testing.T) {
	runFailCase(t, meAirbaseNationsCmd, setterCase{"positional", []string{"extra"}, "takes no positional arguments"})
}
