package main

import (
	"sort"
	"strings"
)

// Semantic memory relevance for the local multilingual E5 model.
//
// E5 cosine scores are compressed: on a 2026-11-25 calibration set (10
// memories, 20 English/Arabic/Lebanese queries) unrelated pairs scored
// 0.72-0.80, so the previous 0.35 cut-off returned every memory and a
// question about a dog could be answered with a laptop observation.
// Expanding recognised object words with their English class name gave
// 20/20 top-1 matches, related scores >= 0.800 and a positive margin over
// every unrelated memory. An object guard removes the remaining overlap.
const semanticMemoryMinimumScore = 0.80

// queryObjectClasses returns the COCO classes named in a memory question,
// including Arabic and Lebanese words ("وين الكباية" -> cup).
func queryObjectClasses(query string) []string {
	seen := map[string]bool{}
	classes := []string{}
	for _, token := range questionTokens(query) {
		for _, candidate := range []string{token, stripArabicDefinite(token)} {
			class, ok := questionObjectTerms[candidate]
			if !ok {
				if _, known := cocoLabels[candidate]; known {
					class, ok = candidate, true
				}
			}
			if ok && !seen[class] {
				seen[class] = true
				classes = append(classes, class)
			}
		}
	}
	sort.Strings(classes)
	return classes
}

// expandMemoryQuery appends English class names for recognised object words
// before the query is embedded.
func expandMemoryQuery(query string) string {
	classes := queryObjectClasses(query)
	if len(classes) == 0 {
		return query
	}
	names := make([]string, 0, len(classes))
	for _, class := range classes {
		names = append(names, labelFor(class).singular)
	}
	return query + " (" + strings.Join(names, ", ") + ")"
}

// memoryMentionsClass reports whether an observation actually contains one
// of the requested object classes.
func memoryMentionsClass(item MemoryObservation, classes []string) bool {
	text := strings.ToLower(item.Summary + " " + item.ExtractedText + " " + item.SceneDescription)
	for _, class := range classes {
		for _, label := range item.ObjectLabels {
			if strings.EqualFold(strings.TrimSpace(label), class) {
				return true
			}
		}
		if strings.Contains(text, class) || strings.Contains(text, strings.ToLower(labelFor(class).singular)) {
			return true
		}
	}
	return false
}

// relevantSemanticMatches applies the calibrated threshold and object guard,
// keeping the original ranking, and trims to limit.
func relevantSemanticMatches(query string, matches []MemoryMatch, limit int) []MemoryMatch {
	classes := queryObjectClasses(query)
	kept := make([]MemoryMatch, 0, len(matches))
	for _, match := range matches {
		if match.Score < semanticMemoryMinimumScore {
			continue
		}
		if len(classes) > 0 && !memoryMentionsClass(match.Observation, classes) {
			continue
		}
		kept = append(kept, match)
	}
	if limit > 0 && len(kept) > limit {
		kept = kept[:limit]
	}
	return kept
}

// latestSightingFirst: for "where did I see the spoon?" the most recent
// memory that contains a spoon answers, not the one worded most like the
// question (on the TECNO a two-day-old spoon won over one from minutes ago).
func latestSightingFirst(query string, matches []MemoryMatch) []MemoryMatch {
	classes := queryObjectClasses(query)
	if len(classes) == 0 || len(matches) < 2 {
		return matches
	}
	sorted := append([]MemoryMatch(nil), matches...)
	sort.SliceStable(sorted, func(i, j int) bool {
		left := memoryMentionsClass(sorted[i].Observation, classes)
		right := memoryMentionsClass(sorted[j].Observation, classes)
		if left != right {
			return left
		}
		return left && sorted[i].Observation.CreatedAt.After(sorted[j].Observation.CreatedAt)
	})
	return sorted
}

// semanticCandidateLimit over-fetches nearest neighbours so the object guard
// can discard unrelated ones without shortening the result list.
func semanticCandidateLimit(limit int) int {
	candidates := limit * 4
	if candidates < 20 {
		candidates = 20
	}
	if candidates > 80 {
		candidates = 80
	}
	return candidates
}
