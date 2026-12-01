package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"mime/multipart"
	"net/http"
	"net/textproto"
	"os"
	"strings"
	"time"
	"unicode"
)

type objectSearchTarget struct {
	Prompt  string
	Display string
}

type ObjectSearchResult struct {
	Query        []string    `json:"query"`
	Matches      []Detection `json:"matches"`
	ProcessingMS int         `json:"processingMs"`
	Provider     string      `json:"provider"`
	Model        string      `json:"model"`
	Limitations  string      `json:"limitations"`
}

var arabicObjectPrompts = map[string]string{
	"شخص": "person", "كرسي": "chair", "باب": "door", "مفتاح": "key",
	"مفاتيح": "keys", "حقيبة": "bag", "هاتف": "phone", "سيارة": "car",
	"حافلة": "bus", "زجاجة": "bottle", "درج": "stairs", "حفرة": "pothole",
	"إشارة": "sign", "ممر مشاة": "crosswalk", "طفاية حريق": "fire extinguisher",
}

func stripObjectDeterminer(value string) string {
	for _, prefix := range []string{"the ", "a ", "an ", "my "} {
		if strings.HasPrefix(value, prefix) {
			return strings.TrimSpace(strings.TrimPrefix(value, prefix))
		}
	}
	return value
}

func validEnglishObjectTarget(value string) bool {
	if len([]rune(value)) < 1 || len([]rune(value)) > 60 || len(strings.Fields(value)) > 6 {
		return false
	}
	for _, char := range value {
		if !((char >= 'a' && char <= 'z') || (char >= '0' && char <= '9') ||
			char == ' ' || char == '-' || char == '\'') {
			return false
		}
	}
	bannedWords := map[string]bool{
		"anything": true, "something": true, "danger": true, "dangerous": true,
		"hazard": true, "hazards": true, "safe": true, "safety": true,
		"clear": true, "obstacles": true, "obstacle": true,
	}
	for _, word := range strings.Fields(value) {
		if bannedWords[word] {
			return false
		}
	}
	return true
}

func parseObjectSearchTarget(question string) (objectSearchTarget, bool) {
	trimmed := strings.TrimSpace(strings.TrimRightFunc(question, func(r rune) bool {
		return unicode.IsPunct(r) || unicode.IsSpace(r)
	}))
	lower := strings.ToLower(trimmed)
	for _, prefix := range []string{
		"please find ", "find ", "look for ", "locate ", "where is ", "where are ",
		"can you see ", "can you find ", "do you see ", "is there ", "are there ",
	} {
		if strings.HasPrefix(lower, prefix) {
			value := stripObjectDeterminer(strings.TrimSpace(strings.TrimPrefix(lower, prefix)))
			if !validEnglishObjectTarget(value) {
				return objectSearchTarget{}, false
			}
			return objectSearchTarget{Prompt: value, Display: value}, true
		}
	}

	for _, prefix := range []string{"ابحث عن ", "أين ", "اين ", "\u0648\u064a\u0646 ", "هل ترى ", "هل يوجد ", "في ", "شايف ", "بتشوف "} {
		if strings.HasPrefix(trimmed, prefix) {
			value := strings.TrimSpace(strings.TrimPrefix(trimmed, prefix))
			value = strings.TrimPrefix(value, "ال")
			if prompt, ok := arabicObjectPrompts[value]; ok && prefix != "في " && prefix != "شايف " && prefix != "بتشوف " {
				return objectSearchTarget{Prompt: prompt, Display: value}, true
			}
			// Things the continuous detector does not know: YOLOE on demand.
			if class, ok := questionObjectTerms[value]; ok && extendedVocabulary[class] {
				return objectSearchTarget{Prompt: class, Display: value}, true
			}
			return objectSearchTarget{}, false
		}
	}
	return objectSearchTarget{}, false
}

func validateObjectSearchResult(result *ObjectSearchResult, expected ...string) error {
	sameQuery := result != nil && len(result.Query) == len(expected)
	for index := 0; sameQuery && index < len(expected); index++ {
		sameQuery = result.Query[index] == expected[index]
	}
	if result == nil || result.Provider != "ultralytics-yoloe" ||
		result.Model != "yoloe-26n-seg" || result.ProcessingMS < 0 ||
		result.ProcessingMS > 120000 || !sameQuery || len(result.Matches) > 20 ||
		len(result.Limitations) > 500 {
		return errors.New("invalid object-search response metadata")
	}
	for _, match := range result.Matches {
		if strings.TrimSpace(match.Name) == "" || len(match.Name) > 100 ||
			match.Kind != "object-search" || match.Source != "yoloe-26n-seg" ||
			math.IsNaN(match.Confidence) || math.IsInf(match.Confidence, 0) ||
			match.Confidence < 0 || match.Confidence > 1 ||
			!containsString([]string{"left", "center", "right"}, match.SpatialPosition) ||
			match.Box == nil || match.Box.Left < 0 || match.Box.Top < 0 ||
			match.Box.Right > 1 || match.Box.Bottom > 1 ||
			match.Box.Left >= match.Box.Right || match.Box.Top >= match.Box.Bottom {
			return errors.New("invalid object-search match")
		}
	}
	return nil
}

func callObjectSearch(
	ctx context.Context,
	target objectSearchTarget,
	frame RawFrame,
) (ObjectSearchResult, error) {
	return callObjectSearchTerms(ctx, []string{target.Prompt}, frame)
}

func callObjectSearchTerms(
	ctx context.Context,
	terms []string,
	frame RawFrame,
) (ObjectSearchResult, error) {
	var result ObjectSearchResult
	jpegData, err := encodeSelectedFrame(frame)
	if err != nil {
		return result, err
	}
	query, err := json.Marshal(terms)
	if err != nil {
		return result, err
	}

	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	header := make(textproto.MIMEHeader)
	header.Set("Content-Disposition", `form-data; name="image"; filename="frame.jpg"`)
	header.Set("Content-Type", "image/jpeg")
	part, err := writer.CreatePart(header)
	if err != nil {
		return result, err
	}
	if _, err := part.Write(jpegData); err != nil {
		return result, err
	}
	if err := writer.WriteField("query", string(query)); err != nil {
		return result, err
	}
	if err := writer.Close(); err != nil {
		return result, err
	}

	url := strings.TrimSpace(os.Getenv("AI_OBJECT_SEARCH_URL"))
	if url == "" {
		url = "http://127.0.0.1:8000/vision/search"
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, url, &body)
	if err != nil {
		return result, err
	}
	request.Header.Set("Content-Type", writer.FormDataContentType())
	request.Header.Set("Accept", "application/json")
	request.Header.Set("Authorization", "Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")))
	client := &http.Client{
		Timeout: 35 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	response, err := client.Do(request)
	if err != nil {
		return result, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return result, remoteServiceError(response, "Object-search service")
	}
	const maximum = 128 * 1024
	data, err := io.ReadAll(io.LimitReader(response.Body, maximum+1))
	if err != nil {
		return result, err
	}
	if len(data) > maximum {
		return result, errors.New("object-search response exceeds 128 KiB")
	}
	if err := json.Unmarshal(data, &result); err != nil {
		return result, err
	}
	if err := validateObjectSearchResult(&result, terms...); err != nil {
		return ObjectSearchResult{}, err
	}
	return result, nil
}

func objectSearchAnswer(
	target objectSearchTarget,
	result ObjectSearchResult,
	arabic bool,
) AssistantProviderAnswer {
	if len(result.Matches) == 0 {
		if arabic {
			return AssistantProviderAnswer{
				Answer: fmt.Sprintf("لم أكتشف %s في هذه الصورة. قد يكون خارج مجال الرؤية أو محجوباً أو صغيراً، أو قد يكون النموذج أخطأ. هذه ليست إفادة بأن المكان آمن.", target.Display),
				Source: "local:yoloe-26n",
			}
		}
		return AssistantProviderAnswer{
			Answer: fmt.Sprintf("I did not detect %s in this frame. It may be out of view, occluded, too small, or a model miss; this is not a safety clearance.", target.Display),
			Source: "local:yoloe-26n",
		}
	}
	best := result.Matches[0]
	for _, match := range result.Matches[1:] {
		if match.Confidence > best.Confidence {
			best = match
		}
	}
	direction := directionForBox(best.Box, false)
	if arabic {
		direction = map[string]string{
			"left": " على اليسار", "center": " في الوسط", "right": " على اليمين",
		}[best.SpatialPosition]
		return AssistantProviderAnswer{
			Answer: fmt.Sprintf("وجدت تطابقاً بصرياً محتملاً مع %s%s (ثقة النموذج نحو %.0f%%). هذا لا يضمن الهوية أو المسافة أو السلامة.", target.Display, direction, best.Confidence*100),
			Source: "local:yoloe-26n",
		}
	}
	return AssistantProviderAnswer{
		Answer: fmt.Sprintf("I found a possible visual match for %s%s (about %.0f%% model confidence). This does not guarantee identity, distance, or safety.", target.Display, direction, best.Confidence*100),
		Source: "local:yoloe-26n",
	}
}
