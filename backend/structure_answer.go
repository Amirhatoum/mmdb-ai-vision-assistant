package main

import (
	"context"
	"fmt"
	"strings"
)

// The COCO detector has no door, wall or stair classes, so pointing the
// camera at a wall or a doorway produced "no supported objects". The local
// open-vocabulary YOLOE model (already used for "find ..." questions) is
// asked for these structures on general and structure-targeted questions.
// Measured 100-270 ms per frame on CPU after its first load.

var structureSearchTerms = []string{"door", "wall", "stairs"}

const structureMentionConfidence = 0.30

var structureQuestionTerms = map[string]string{
	"door": "door", "doors": "door", "doorway": "door", "باب": "door", "ابواب": "door", "أبواب": "door",
	"wall": "wall", "walls": "wall", "حيط": "wall", "حائط": "wall", "جدار": "wall", "حيطان": "wall",
	"stairs": "stairs", "staircase": "stairs", "steps": "stairs", "درج": "stairs", "سلم": "stairs", "سلالم": "stairs",
}

var structureLabels = map[string][2]string{
	"door":   {"a door", "باباً"},
	"wall":   {"a wall", "حائطاً"},
	"stairs": {"stairs", "درجاً"},
}

var arabicPositions = map[string]string{"left": "على اليسار", "center": "في الوسط", "right": "على اليمين"}

// structureTarget returns the structure a question asks about, if any.
func structureTarget(question string) (string, bool) {
	for _, token := range questionTokens(question) {
		for _, candidate := range []string{token, stripArabicDefinite(token)} {
			if term, ok := structureQuestionTerms[candidate]; ok {
				return term, true
			}
		}
	}
	return "", false
}

// shouldSearchStructures runs the extra pass for structure questions and
// for general scene questions, not for questions about a specific COCO
// object where a wall mention would be noise.
func shouldSearchStructures(question string) bool {
	if _, ok := structureTarget(question); ok {
		return true
	}
	_, _, found, _ := targetedObject(question)
	return !found
}

// bestStructureMatches keeps the most confident match per structure term.
func bestStructureMatches(matches []Detection) map[string]Detection {
	best := map[string]Detection{}
	for _, match := range matches {
		name := strings.ToLower(strings.TrimSpace(match.Name))
		if _, known := structureLabels[name]; !known || match.Confidence < structureMentionConfidence {
			continue
		}
		if current, ok := best[name]; !ok || match.Confidence > current.Confidence {
			best[name] = match
		}
	}
	return best
}

func structurePhrase(term string, match Detection, arabic bool) string {
	label := structureLabels[term]
	if arabic {
		return label[1] + " " + arabicPositions[match.SpatialPosition]
	}
	position := map[string]string{"left": "on the left", "center": "ahead", "right": "on the right"}[match.SpatialPosition]
	return label[0] + " " + position
}

// mergeStructureAnswer combines the COCO answer with structure matches.
func mergeStructureAnswer(question string, local AssistantProviderAnswer, matches []Detection, arabic bool) AssistantProviderAnswer {
	best := bestStructureMatches(matches)
	if target, ok := structureTarget(question); ok {
		match, found := best[target]
		if !found {
			if arabic {
				return AssistantProviderAnswer{Answer: "لم أكتشف " + strings.TrimSuffix(structureLabels[target][1], "اً") + " بوضوح في هذه الصورة. قد يكون خارج مجال الكاميرا أو أن النموذج أخطأ.", Source: "local:yoloe-26n"}
			}
			return AssistantProviderAnswer{Answer: "I could not clearly detect " + structureLabels[target][0] + " in this frame. It may be out of view, or the model may have missed it.", Source: "local:yoloe-26n"}
		}
		if arabic {
			return AssistantProviderAnswer{Answer: "نعم، يبدو أن هناك " + structurePhrase(target, match, true) + ".", Source: "local:yoloe-26n"}
		}
		return AssistantProviderAnswer{Answer: "Yes, there appears to be " + structurePhrase(target, match, false) + ".", Source: "local:yoloe-26n"}
	}
	if len(best) == 0 {
		return local
	}
	phrases := []string{}
	for _, term := range structureSearchTerms {
		if match, ok := best[term]; ok {
			phrases = append(phrases, structurePhrase(term, match, arabic))
		}
	}
	if arabic {
		sentence := "يبدو أن هناك " + strings.Join(phrases, " و") + "."
		if strings.HasPrefix(local.Answer, "لم يحدد كاشف الأجسام") {
			return AssistantProviderAnswer{Answer: sentence + " لم أتعرف على أجسام أخرى.", Source: "local:yoloe-26n"}
		}
		return AssistantProviderAnswer{Answer: local.Answer + " " + sentence, Source: local.Source}
	}
	sentence := "There appears to be " + joinNatural(phrases, false) + "."
	if strings.HasPrefix(local.Answer, "The object detector did not identify") {
		return AssistantProviderAnswer{Answer: sentence + " I did not recognise other objects.", Source: "local:yoloe-26n"}
	}
	return AssistantProviderAnswer{Answer: local.Answer + " " + sentence, Source: local.Source}
}

// searchStructures asks YOLOE for doors, walls and stairs with a short
// deadline so a slow first model load never delays the spoken answer long.
func searchStructures(ctx context.Context, frame RawFrame) ([]Detection, error) {
	result, err := callObjectSearchTerms(ctx, structureSearchTerms, frame)
	if err != nil {
		return nil, fmt.Errorf("structure search: %w", err)
	}
	return result.Matches, nil
}
