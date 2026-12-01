package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/textproto"
	"os"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

const (
	assistantFrameMaxAge     = 5 * time.Second
	assistantDetectionMaxAge = 10 * time.Second
	assistantAnswerLimit     = 1200
)

type AssistantContextTurn struct {
	Question string `json:"question"`
	Answer   string `json:"answer"`
}

type AssistantQuery struct {
	RequestID  string                 `json:"requestId"`
	Question   string                 `json:"question"`
	Language   string                 `json:"language"`
	AllowCloud bool                   `json:"allowCloud"`
	Context    []AssistantContextTurn `json:"context"`
	// Location is sent only with weather questions, when the user allowed
	// location access on the phone.
	Location *AssistantLocation `json:"location,omitempty"`
}

type AssistantProviderAnswer struct {
	Answer string `json:"answer"`
	Source string `json:"source"`
}

type assistantSnapshot struct {
	frame        RawFrame
	frameAt      time.Time
	detections   DetectionResult
	detectionsAt time.Time
	scene        *SceneObservation
	sceneAt      time.Time
	ocrText      string
	ocrAt        time.Time
}

func cleanAssistantText(value string, maximum int) string {
	value = strings.Join(strings.Fields(value), " ")
	runes := []rune(value)
	if len(runes) > maximum {
		runes = runes[:maximum]
	}
	return string(runes)
}

func validAssistantID(value string) bool {
	if len(value) == 0 || len(value) > 64 {
		return false
	}
	for _, c := range value {
		if !((c >= 'a' && c <= 'z') ||
			(c >= 'A' && c <= 'Z') ||
			(c >= '0' && c <= '9') || c == '-' || c == '_') {
			return false
		}
	}
	return true
}

func normalizeAssistantQuery(query AssistantQuery) (AssistantQuery, error) {
	if !validAssistantID(query.RequestID) {
		return query, errors.New("invalid request ID")
	}
	query.Question = cleanAssistantText(query.Question, 500)
	if len([]rune(query.Question)) < 2 {
		return query, errors.New("question is required")
	}
	if strings.HasPrefix(strings.ToLower(query.Language), "ar") {
		query.Language = "ar"
	} else {
		query.Language = "en"
	}
	if len(query.Context) > 4 {
		query.Context = query.Context[len(query.Context)-4:]
	}
	cleaned := make([]AssistantContextTurn, 0, len(query.Context))
	for _, turn := range query.Context {
		turn.Question = cleanAssistantText(turn.Question, 300)
		turn.Answer = cleanAssistantText(turn.Answer, 600)
		if turn.Question != "" && turn.Answer != "" {
			cleaned = append(cleaned, turn)
		}
	}
	query.Context = cleaned
	return query, nil
}

func cloudQuestionsEnabled() bool {
	enabled, err := strconv.ParseBool(
		strings.TrimSpace(os.Getenv("MMDB_VLM_ENABLED")),
	)
	return err == nil && enabled
}

func directionForBox(box *BoundingBox, arabic bool) string {
	if box == nil {
		return ""
	}
	center := (box.Left + box.Right) / 2
	if center < 1.0/3.0 {
		if arabic {
			return " على اليسار"
		}
		return " on the left"
	}
	if center > 2.0/3.0 {
		if arabic {
			return " على اليمين"
		}
		return " on the right"
	}
	if arabic {
		return " في الوسط"
	}
	return " in the center"
}

func freshDetections(snapshot assistantSnapshot, now time.Time) []Detection {
	if snapshot.detectionsAt.IsZero() ||
		now.Sub(snapshot.detectionsAt) > assistantDetectionMaxAge ||
		snapshot.detectionsAt.After(now.Add(2*time.Second)) {
		return nil
	}

	best := make(map[string]Detection)
	for _, item := range snapshot.detections.Objects {
		if item.Confidence < 0.4 {
			continue
		}
		key := strings.ToLower(item.Name)
		if previous, ok := best[key]; !ok || item.Confidence > previous.Confidence {
			best[key] = item
		}
	}
	result := make([]Detection, 0, len(best))
	for _, item := range best {
		result = append(result, item)
	}
	sort.Slice(result, func(i, j int) bool {
		return result[i].Confidence > result[j].Confidence
	})
	if len(result) > 8 {
		result = result[:8]
	}
	return result
}

func localObservationSummary(snapshot assistantSnapshot, now time.Time) string {
	parts := make([]string, 0, 12)
	for _, item := range freshDetections(snapshot, now) {
		parts = append(parts, fmt.Sprintf(
			"YOLO identified %s%s (confidence %.0f%%)",
			item.Name,
			directionForBox(item.Box, false),
			item.Confidence*100,
		))
	}
	if snapshot.scene != nil && now.Sub(snapshot.sceneAt) <= 10*time.Second {
		parts = append(parts, fmt.Sprintf(
			"Structured scene: door=%s; path=%s; dogContext=%s",
			snapshot.scene.DoorState,
			snapshot.scene.PathState,
			snapshot.scene.DogContext,
		))
	}
	if snapshot.ocrText != "" && now.Sub(snapshot.ocrAt) <= 30*time.Second {
		parts = append(parts, "Recent requested OCR text: "+cleanAssistantText(snapshot.ocrText, 600))
	}
	if len(parts) == 0 {
		return "No current local object, scene, or OCR observations are available."
	}
	return strings.Join(parts, "\n")
}

func localAssistantAnswer(
	query AssistantQuery,
	snapshot assistantSnapshot,
	now time.Time,
) AssistantProviderAnswer {
	arabic := query.Language == "ar"
	normalized := strings.ToLower(query.Question)

	if strings.Contains(normalized, "behind me") ||
		strings.Contains(normalized, "what is behind") ||
		strings.Contains(normalized, "خلفي") ||
		strings.Contains(normalized, "ورائي") {
		answer := "I cannot see behind you. I can only analyze the direction the camera is pointing."
		if arabic {
			answer = "لا أستطيع رؤية ما خلفك. أستطيع تحليل الاتجاه الذي تشير إليه الكاميرا فقط."
		}
		return AssistantProviderAnswer{Answer: answer, Source: "local:safety"}
	}

	if strings.Contains(normalized, "safe to cross") ||
		strings.Contains(normalized, "road clear") ||
		strings.Contains(normalized, "safe to walk") ||
		strings.Contains(normalized, "آمن للعبور") ||
		strings.Contains(normalized, "الطريق آمن") {
		answer := "I cannot confirm that a road or path is safe. Use your usual mobility aid and ask a person for help when needed."
		if arabic {
			answer = "لا يمكنني تأكيد أن الطريق آمن. استخدم وسيلة التنقل المعتادة واطلب مساعدة شخص عند الحاجة."
		}
		return AssistantProviderAnswer{Answer: answer, Source: "local:safety"}
	}

	return AssistantProviderAnswer{
		Answer: localObjectAnswer(query, groupedFreshDetections(snapshot, now)),
		Source: "local:yolo",
	}
}

// cloudSafeFrame blurs every face before a picture leaves the server for the
// vision-language model. Without face boxes nothing is sent (the answer then
// comes from the local detector).
func cloudSafeFrame(ctx context.Context, frame RawFrame) (RawFrame, error) {
	faces, err := faceBoxDetector(ctx, frame)
	if err != nil {
		return RawFrame{}, fmt.Errorf("faces could not be blurred: %w", err)
	}
	safe := RawFrame{Width: frame.Width, Height: frame.Height, Pixels: append([]byte(nil), frame.Pixels...)}
	for _, face := range faces {
		pixelateRegion(safe, expandBox(face, 0.35), 0)
	}
	return safe, nil
}

var (
	// "it is safe", "looks clear", "safe to cross", "path is clear" ...
	claimsSafeEnglish = regexp.MustCompile(`(?i)\b(is|it's|its|looks|seems|appears|are|all)\s+(safe|clear)\b|\bsafe\s+to\b|\b(path|road|way)\s+is\s+(clear|free)\b`)
	negatedEnglish    = regexp.MustCompile(`(?i)\b(not|cannot|can't|never|no)\b[^.]{0,30}\b(safe|clear)\b`)
	claimsSafeArabic  = regexp.MustCompile(`(^|\s)(آمن|آمنة|امن|امنة|سالك|سالكة)([\s.،!؟]|$)|فاضي الطريق|الطريق فاضي`)
	negatedArabic     = regexp.MustCompile(`(مش|ما|لا|ليس|مو)\s+\S*\s*(آمن|امن|سالك)|ما فيني (أكد|اكد)`)
)

// claimsSafety: the assistant must never say that something is safe.
func claimsSafety(answer string) bool {
	if claimsSafeEnglish.MatchString(answer) && !negatedEnglish.MatchString(answer) {
		return true
	}
	return claimsSafeArabic.MatchString(answer) && !negatedArabic.MatchString(answer)
}

func callQuestionProvider(
	ctx context.Context,
	query AssistantQuery,
	snapshot assistantSnapshot,
	now time.Time,
) (_ AssistantProviderAnswer, err error) {
	var result AssistantProviderAnswer
	if ok, why := vlmUsageState.reserve(time.Now()); !ok {
		return result, fmt.Errorf("vision-language model not used: %s", why)
	}
	started := time.Now()
	defer func() { vlmUsageState.record(time.Now(), time.Since(started), err) }()
	safeFrame, err := cloudSafeFrame(ctx, snapshot.frame)
	if err != nil {
		return result, err
	}
	jpegData, err := encodeSelectedFrame(safeFrame)
	if err != nil {
		return result, err
	}
	metadata, err := json.Marshal(map[string]any{
		"question":     query.Question,
		"language":     query.Language,
		"context":      query.Context,
		"observations": localObservationSummary(snapshot, now),
	})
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
	if err := writer.WriteField("metadata", string(metadata)); err != nil {
		return result, err
	}
	if err := writer.Close(); err != nil {
		return result, err
	}

	url := strings.TrimSpace(os.Getenv("AI_QUESTION_URL"))
	if url == "" {
		url = "http://127.0.0.1:8000/vision/question"
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, &body)
	if err != nil {
		return result, err
	}
	req.Header.Set("Content-Type", writer.FormDataContentType())
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")))

	client := &http.Client{
		Timeout: 10 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	response, err := client.Do(req)
	if err != nil {
		return result, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return result, remoteServiceError(response, "Question service")
	}
	const maxResponse = 64 * 1024
	data, err := io.ReadAll(io.LimitReader(response.Body, maxResponse+1))
	if err != nil {
		return result, err
	}
	if len(data) > maxResponse {
		return result, errors.New("question response exceeds 64 KiB")
	}
	if err := json.Unmarshal(data, &result); err != nil {
		return result, err
	}
	result.Answer = cleanAssistantText(result.Answer, assistantAnswerLimit)
	result.Source = cleanAssistantText(result.Source, 120)
	if result.Answer == "" || !strings.HasPrefix(result.Source, "gemini:") {
		return AssistantProviderAnswer{}, errors.New("invalid question response")
	}
	if claimsSafety(result.Answer) {
		return AssistantProviderAnswer{}, errors.New("question answer claimed safety; local answer used")
	}
	return result, nil
}

func (s *VisionSession) requestAssistant(query AssistantQuery) error {
	normalized, err := normalizeAssistantQuery(query)
	if err != nil {
		return err
	}
	select {
	case s.assistantSlots <- struct{}{}:
		go s.runAssistant(normalized)
		return nil
	default:
		return errors.New("an assistant question is already pending")
	}
}

func (s *VisionSession) runAssistant(query AssistantQuery) {
	defer func() { <-s.assistantSlots }()
	startedAt := time.Now()

	snapshot := s.assistantSnapshot()
	now := time.Now().UTC()
	if answer, ok := s.answerWithoutCamera(query, now); ok {
		s.sendAssistantAnswer(query, answer, now, false, "", startedAt)
		return
	}
	if snapshot.frameAt.IsZero() ||
		now.Sub(snapshot.frameAt) > assistantFrameMaxAge ||
		snapshot.frameAt.After(now.Add(2*time.Second)) {
		_ = s.send(map[string]any{
			"type":      "assistant.error",
			"version":   1,
			"requestId": query.RequestID,
			"message":   "A fresh camera frame is unavailable. Hold the phone steady and try again.",
		})
		return
	}

	// "Where is the chair (I saw)?": from what the camera saw in this
	// session, before any slower search.
	if recent, ok := s.recentSightingAnswer(query.Question, query.Language == "ar", snapshot, now); ok {
		s.sendAssistantAnswer(query, AssistantProviderAnswer{Answer: recent, Source: "local:scene-memory"}, snapshot.frameAt, false, "", startedAt)
		return
	}
	if closeAnswer, ok := s.tooCloseAnswer(query.Language == "ar", now); ok {
		s.sendAssistantAnswer(query, AssistantProviderAnswer{Answer: closeAnswer, Source: "local:too-close"}, snapshot.frameAt, false, "", startedAt)
		return
	}

	// Dark or shaky frames are checked rather than repaired (frame_quality.go).
	arabic := query.Language == "ar"
	dimNote := false
	if quality, ok := measureFrameQuality(snapshot.frame); ok {
		if quality.tooDark() {
			s.sendAssistantAnswer(query, AssistantProviderAnswer{Answer: tooDarkAnswer(arabic), Source: "local:too-dark"}, snapshot.frameAt, false, "", startedAt)
			return
		}
		if quality.shaky() {
			sharper, sharperQuality, ok := s.sharperSnapshot(snapshot, quality)
			if !ok {
				s.sendAssistantAnswer(query, AssistantProviderAnswer{Answer: holdStillAnswer(arabic), Source: "local:shaky"}, sharper.frameAt, false, "", startedAt)
				return
			}
			fmt.Printf("Shaky frame replaced: sharpness %.1f -> %.1f\n", quality.sharpness, sharperQuality.sharpness)
			snapshot = sharper
			now = time.Now().UTC()
			forgetVLMPrefetch(s) // it described the shaky frame
		}
		dimNote = quality.dim()
	}

	answer := localAssistantAnswer(query, snapshot, now)
	notice := ""
	usedCloud := false
	searchTarget, isObjectSearch := parseObjectSearchTarget(query.Question)
	if classifyQuestion(query.Question) == intentWalking {
		// Walking questions combine fresh detections with a door, wall and
		// stairs search; the answer never confirms that a path is safe.
		ctx, cancel := context.WithTimeout(s.ctx, 4*time.Second)
		structures, err := searchStructures(ctx, snapshot.frame)
		cancel()
		if err != nil && s.ctx.Err() == nil {
			fmt.Println("Door/wall/stairs search unavailable for walking question:", err)
		}
		answer = walkingAnswer(groupedFreshDetections(snapshot, now), structures, query.Language == "ar")
	} else if isObjectSearch {
		ctx, cancel := context.WithTimeout(s.ctx, 35*time.Second)
		searchResult, err := callObjectSearch(ctx, searchTarget, snapshot.frame)
		cancel()
		if err == nil {
			answer = objectSearchAnswer(searchTarget, searchResult, query.Language == "ar")
		} else if s.ctx.Err() == nil {
			fmt.Println("On-demand local object search unavailable; using continuous detector:", err)
			notice = "On-demand local object search was unavailable; this answer uses the smaller continuous detector."
		}
	} else if !(query.AllowCloud && cloudQuestionsEnabled()) && shouldSearchStructures(query.Question) {
		ctx, cancel := context.WithTimeout(s.ctx, 4*time.Second)
		structures, err := searchStructures(ctx, snapshot.frame)
		cancel()
		if err == nil {
			answer = mergeStructureAnswer(query.Question, answer, structures, query.Language == "ar")
		} else if s.ctx.Err() == nil {
			fmt.Println("Door/wall/stairs search unavailable; using continuous detector:", err)
		}
	} else if query.AllowCloud && cloudQuestionsEnabled() {
		ctx, cancel := context.WithTimeout(s.ctx, 10*time.Second)
		var providerAnswer AssistantProviderAnswer
		err := errors.New("no answer")
		// The description started while the user was still speaking.
		if prefetch := s.takeVLMPrefetch(query.Language, now); prefetch != nil && isDescribeQuestion(query.Question) {
			select {
			case <-prefetch.done:
			case <-ctx.Done():
			}
			select {
			case <-prefetch.done:
				providerAnswer, err = prefetch.answer, prefetch.err
				if err == nil {
					fmt.Printf("VLM prefetch used, ready %s after the question\n",
						time.Since(startedAt).Round(time.Millisecond))
				}
			default:
			}
		}
		if err != nil {
			providerAnswer, err = callQuestionProvider(ctx, query, snapshot, now)
		}
		cancel()
		if err == nil {
			answer = providerAnswer
			usedCloud = true
			go s.rememberVLMAnswer(providerAnswer.Answer, snapshot, now)
			s.noteVLMMentions(providerAnswer.Answer, snapshot.frameAt)
			// A confirmed obstacle close ahead is said first.
			if hazard, ok := immediateHazard(s.assistantSnapshot(), time.Now().UTC()); ok {
				answer.Answer = withHazardFirst(answer.Answer, hazard, query.Language == "ar")
			}
		} else if s.ctx.Err() == nil {
			fmt.Println("On-demand image question unavailable; using local evidence:", err)
			notice = "Cloud image analysis was unavailable; this answer uses local object detection."
			answer.Answer = limitedLocalAnswer(answer.Answer, query.Language == "ar")
		}
	}

	if dimNote {
		answer.Answer = withDimNote(answer.Answer, arabic)
	}
	s.sendAssistantAnswer(query, answer, snapshot.frameAt, usedCloud, notice, startedAt)
}

func (s *VisionSession) sendAssistantAnswer(
	query AssistantQuery,
	answer AssistantProviderAnswer,
	capturedAt time.Time,
	usedCloud bool,
	notice string,
	startedAt time.Time,
) {
	_ = s.send(map[string]any{
		"type":       "assistant.answer",
		"version":    1,
		"requestId":  query.RequestID,
		"answer":     answer.Answer,
		"source":     answer.Source,
		"capturedAt": capturedAt.Format(time.RFC3339Nano),
		"usedCloud":  usedCloud,
		"notice":     notice,
	})
	saveConversationTurn(s.ctx, ConversationTurn{
		OwnerID:    s.userID,
		Question:   query.Question,
		Answer:     answer.Answer,
		Language:   query.Language,
		Source:     answer.Source,
		UsedCloud:  usedCloud,
		CapturedAt: capturedAt,
	})
	fmt.Printf(
		"Assistant answer source=%s cloud=%t latency=%s\n",
		answer.Source,
		usedCloud,
		time.Since(startedAt).Round(time.Millisecond),
	)
}

// answerWithoutCamera handles questions that do not concern the camera
// view: time, weather, emergencies and general knowledge. They no longer
// need a fresh frame, and never fall through to the object detector.
func (s *VisionSession) answerWithoutCamera(query AssistantQuery, now time.Time) (AssistantProviderAnswer, bool) {
	arabic := query.Language == "ar"
	switch classifyQuestion(query.Question) {
	case intentTimeDate:
		return timeDateAnswer(query.Question, now, arabic), true
	case intentEmergency:
		return emergencyAnswer(arabic), true
	case intentWeather:
		location := query.Location
		if !validLocation(location) {
			location = defaultWeatherLocation()
		}
		if location == nil {
			return weatherUnavailableAnswer("location", arabic), true
		}
		ctx, cancel := context.WithTimeout(s.ctx, 8*time.Second)
		report, err := fetchWeather(ctx, *location, now)
		cancel()
		if err != nil {
			fmt.Println("Live weather unavailable:", err)
			return weatherUnavailableAnswer("provider", arabic), true
		}
		return weatherAnswer(report, arabic), true
	case intentGeneral:
		ctx, cancel := context.WithTimeout(s.ctx, 18*time.Second)
		answer, err := callGeneralQuestion(ctx, query)
		cancel()
		if err != nil {
			fmt.Println("General question provider unavailable:", err)
			if arabic {
				return AssistantProviderAnswer{Answer: "هيدا سؤال عام وما قدرت جاوبه هلق لأنو المساعد العام مش متوفر. فيني ساعدك بشي قدامك؟", Source: "local:general"}, true
			}
			return AssistantProviderAnswer{Answer: "That is a general question, and the general assistant is not available right now. I can still help with what is in front of you.", Source: "local:general"}, true
		}
		return answer, true
	}
	return AssistantProviderAnswer{}, false
}

func callGeneralQuestion(ctx context.Context, query AssistantQuery) (_ AssistantProviderAnswer, err error) {
	var result AssistantProviderAnswer
	// The same Gemini key answers general questions: they count toward the
	// same per-minute and per-day limits.
	if ok, why := vlmUsageState.reserve(time.Now()); !ok {
		return result, errors.New("Gemini usage guard: " + why)
	}
	started := time.Now()
	defer func() { vlmUsageState.record(time.Now(), time.Since(started), err) }()
	body, err := json.Marshal(map[string]any{
		"question": query.Question,
		"language": query.Language,
		"context":  query.Context,
	})
	if err != nil {
		return result, err
	}
	url := strings.TrimSpace(os.Getenv("AI_GENERAL_QUESTION_URL"))
	if url == "" {
		url = "http://127.0.0.1:8000/vision/general-question"
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(body))
	if err != nil {
		return result, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")))
	client := &http.Client{
		Timeout:       18 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	response, err := client.Do(req)
	if err != nil {
		return result, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return result, remoteServiceError(response, "General question service")
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, 64*1024+1))
	if err != nil {
		return result, err
	}
	if len(data) > 64*1024 {
		return result, errors.New("general question response exceeds 64 KiB")
	}
	if err := json.Unmarshal(data, &result); err != nil {
		return result, err
	}
	result.Answer = cleanAssistantText(result.Answer, assistantAnswerLimit)
	result.Source = cleanAssistantText(result.Source, 120)
	if result.Answer == "" || !strings.HasPrefix(result.Source, "gemini:") {
		return AssistantProviderAnswer{}, errors.New("invalid general question response")
	}
	return result, nil
}
