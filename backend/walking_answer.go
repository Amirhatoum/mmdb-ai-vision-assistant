package main

import (
	"strings"
)

// walkingAnswer answers "can I walk now?" from the current frame only.
//
// A monocular camera and an 80-class detector cannot prove that a path is
// safe, so the answer names visible obstacles with their side and always
// states that the route is not confirmed. It never says "yes, walk".
func walkingAnswer(groups []detectionGroup, structures []Detection, arabic bool) AssistantProviderAnswer {
	ahead := []string{}
	sides := []string{}
	for _, group := range groups {
		phrase := describeGroup(group, arabic)
		if group.box != nil {
			center := (group.box.Left + group.box.Right) / 2
			if center >= 0.25 && center <= 0.75 {
				ahead = append(ahead, strings.TrimSuffix(phrase, directionForBox(group.box, arabic)))
				continue
			}
		}
		sides = append(sides, phrase)
	}
	best := bestStructureMatches(structures)
	for _, term := range structureSearchTerms {
		match, ok := best[term]
		if !ok {
			continue
		}
		if match.SpatialPosition == "center" {
			ahead = append(ahead, walkingStructureNames[term][boolIndex(arabic)])
		} else {
			sides = append(sides, walkingStructureNames[term][boolIndex(arabic)]+
				map[bool]string{true: " ", false: " on the "}[arabic]+
				map[bool]map[string]string{
					true:  {"left": "على اليسار", "right": "على اليمين"},
					false: {"left": "left", "right": "right"},
				}[arabic][match.SpatialPosition])
		}
	}
	if len(ahead) > 4 {
		ahead = ahead[:4]
	}
	if len(sides) > 3 {
		sides = sides[:3]
	}

	parts := []string{}
	if arabic {
		if len(ahead) > 0 {
			parts = append(parts, "في "+joinNatural(ahead, true)+" ظاهر قدامك، انتبه.")
		}
		if len(sides) > 0 {
			parts = append(parts, "وكمان في "+joinNatural(sides, true)+".")
		}
		if len(ahead) == 0 && len(sides) == 0 {
			parts = append(parts, "ما شفت عوائق واضحة بالصورة، بس هيدا ما بيعني إنو الطريق آمن.")
		} else {
			parts = append(parts, "ما فيني أكّد إنو الطريق آمن.")
		}
		parts = append(parts, "استعمل عصاك أو وسيلتك المعتادة، واسأل حدا إذا لزم.")
		return AssistantProviderAnswer{Answer: strings.Join(parts, " "), Source: "local:walking"}
	}
	if len(ahead) > 0 {
		parts = append(parts, "I can see "+joinNatural(ahead, false)+" in your way. Be careful.")
	}
	if len(sides) > 0 {
		parts = append(parts, "There is also "+joinNatural(sides, false)+".")
	}
	if len(ahead) == 0 && len(sides) == 0 {
		parts = append(parts, "I don't see clear obstacles in the picture, but that does not mean the path is safe.")
	} else {
		parts = append(parts, "I cannot confirm that the path is safe.")
	}
	parts = append(parts, "Use your cane or usual mobility aid, and ask someone if needed.")
	return AssistantProviderAnswer{Answer: strings.Join(parts, " "), Source: "local:walking"}
}

// Nominative forms: "في باب" (there is a door), not the accusative used in
// "أرى باباً".
var walkingStructureNames = map[string][2]string{
	"door":   {"a door", "باب"},
	"wall":   {"a wall", "حيط"},
	"stairs": {"stairs", "درج"},
}

func boolIndex(value bool) int {
	if value {
		return 1
	}
	return 0
}
