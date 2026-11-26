package main

import (
	"encoding/json"
	"fmt"
	"os"
	"sort"
	"testing"
)

// TestSignEvaluation classifies the OCR readings produced by
// tools/evaluate_sign_ocr.py with the production sign rules. It runs only
// when MMDB_SIGN_EVAL points at that tool's JSON output.
func TestSignEvaluation(t *testing.T) {
	path := os.Getenv("MMDB_SIGN_EVAL")
	if path == "" {
		t.Skip("set MMDB_SIGN_EVAL to an evaluate_sign_ocr.py result file")
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var report struct {
		Results []struct {
			Label     string `json:"label"`
			Kind      string `json:"kind"`
			Condition string `json:"condition"`
			OCR       string `json:"ocr"`
		} `json:"results"`
	}
	if err := json.Unmarshal(data, &report); err != nil {
		t.Fatal(err)
	}
	type tally struct{ total, correct, missed, wrong, falseAlarm int }
	byCondition := map[string]*tally{}
	for _, result := range report.Results {
		entry := byCondition[result.Condition]
		if entry == nil {
			entry = &tally{}
			byCondition[result.Condition] = entry
		}
		entry.total++
		kind, found := classifySign(result.OCR)
		switch {
		case result.Kind == "" && !found, found && string(kind) == result.Kind:
			entry.correct++
		case result.Kind == "" && found:
			entry.falseAlarm++
			fmt.Printf("false alarm %-10s %q -> %s\n", result.Condition, result.OCR, kind)
		case !found:
			entry.missed++
			fmt.Printf("missed      %-10s %q (label %q)\n", result.Condition, result.OCR, result.Label)
		default:
			entry.wrong++
			fmt.Printf("wrong       %-10s %q -> %s (label %s)\n", result.Condition, result.OCR, kind, result.Kind)
		}
	}
	conditions := make([]string, 0, len(byCondition))
	for condition := range byCondition {
		conditions = append(conditions, condition)
	}
	sort.Strings(conditions)
	fmt.Println("| Condition | Images | Correct | Missed | Wrong kind | False alarm |")
	fmt.Println("|---|---|---|---|---|---|")
	for _, condition := range conditions {
		entry := byCondition[condition]
		fmt.Printf("| %s | %d | %d | %d | %d | %d |\n", condition, entry.total, entry.correct, entry.missed, entry.wrong, entry.falseAlarm)
	}
}
