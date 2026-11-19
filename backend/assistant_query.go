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
	"sort"
	"strconv"
	"strings"
	"time"
)

const (
	assistantFrameMaxAge = 5 * time.Second
	assistantAnswerLimit = 1200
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

func arabicObjectName(name string) string {
	translations := map[string]string{
		"person": "شخص", "chair": "كرسي", "dog": "كلب",
		"cat": "قطة", "car": "سيارة", "bus": "حافلة",
		"truck": "شاحنة", "bicycle": "دراجة", "bottle": "زجاجة",
		"cup": "كوب", "book": "كتاب", "cell phone": "هاتف",
		"laptop": "حاسوب", "tv": "شاشة", "backpack": "حقيبة ظهر",
		"traffic light": "إشارة مرور",
	}
	if translated, ok := translations[strings.ToLower(name)]; ok {
		return translated
	}
	return name
}

func freshDetections(snapshot assistantSnapshot, now time.Time) []Detection {
	if snapshot.detectionsAt.IsZero() ||
		now.Sub(snapshot.detectionsAt) > assistantFrameMaxAge ||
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

	detections := freshDetections(snapshot, now)
	if len(detections) == 0 {
		answer := "The object detector did not identify supported objects in the latest camera frame. This does not mean the area is clear or safe."
		if arabic {
			answer = "لم يحدد كاشف الأجسام عناصر مدعومة في أحدث إطار للكاميرا. هذا لا يعني أن المنطقة خالية أو آمنة."
		}
		return AssistantProviderAnswer{Answer: answer, Source: "local:yolo"}
	}

	descriptions := make([]string, 0, len(detections))
	for _, item := range detections {
		name := item.Name
		if arabic {
			name = arabicObjectName(name)
		}
		descriptions = append(descriptions, name+directionForBox(item.Box, arabic))
	}
	joined := strings.Join(descriptions, ", ")
	answer := "The object detector identified " + joined + ". It cannot reliably answer colors, relationships, exact distance, or whether the path is safe without configured on-demand image analysis."
	if arabic {
		answer = "حدد كاشف الأجسام " + joined + ". لا يمكنه تحديد الألوان أو العلاقات أو المسافة الدقيقة أو سلامة المسار بشكل موثوق من دون تحليل صورة اختياري ومهيأ."
	}
	return AssistantProviderAnswer{Answer: answer, Source: "local:yolo"}
}

func callQuestionProvider(
	ctx context.Context,
	query AssistantQuery,
	snapshot assistantSnapshot,
	now time.Time,
) (AssistantProviderAnswer, error) {
	var result AssistantProviderAnswer
	jpegData, err := encodeSelectedFrame(snapshot.frame)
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
		Timeout: 25 * time.Second,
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

	answer := localAssistantAnswer(query, snapshot, now)
	notice := ""
	usedCloud := false
	searchTarget, isObjectSearch := parseObjectSearchTarget(query.Question)
	if isObjectSearch {
		ctx, cancel := context.WithTimeout(s.ctx, 35*time.Second)
		searchResult, err := callObjectSearch(ctx, searchTarget, snapshot.frame)
		cancel()
		if err == nil {
			answer = objectSearchAnswer(searchTarget, searchResult, query.Language == "ar")
		} else if s.ctx.Err() == nil {
			fmt.Println("On-demand local object search unavailable; using continuous detector:", err)
			notice = "On-demand local object search was unavailable; this answer uses the smaller continuous detector."
		}
	} else if query.AllowCloud && cloudQuestionsEnabled() {
		ctx, cancel := context.WithTimeout(s.ctx, 25*time.Second)
		providerAnswer, err := callQuestionProvider(ctx, query, snapshot, now)
		cancel()
		if err == nil {
			answer = providerAnswer
			usedCloud = true
		} else if s.ctx.Err() == nil {
			fmt.Println("On-demand image question unavailable; using local evidence:", err)
			notice = "Cloud image analysis was unavailable; this answer uses local object detection."
		}
	}

	_ = s.send(map[string]any{
		"type":       "assistant.answer",
		"version":    1,
		"requestId":  query.RequestID,
		"answer":     answer.Answer,
		"source":     answer.Source,
		"capturedAt": snapshot.frameAt.Format(time.RFC3339Nano),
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
		CapturedAt: snapshot.frameAt,
	})
	fmt.Printf(
		"Assistant answer source=%s cloud=%t latency=%s\n",
		answer.Source,
		usedCloud,
		time.Since(startedAt).Round(time.Millisecond),
	)
}
