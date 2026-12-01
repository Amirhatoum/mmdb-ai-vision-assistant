package main

import (
	"os"
	"strings"
	"time"
	_ "time/tzdata"
)

// questionIntent is the capability a spoken question needs. Mobile already
// routes reading, memory, location and assistant commands before a question
// reaches the backend; everything else used to go to the object detector,
// so "what's the weather?" was answered with a list of chairs.
type questionIntent string

const (
	intentVisual    questionIntent = "visual"
	intentWalking   questionIntent = "walking"
	intentWeather   questionIntent = "weather"
	intentTimeDate  questionIntent = "time"
	intentEmergency questionIntent = "emergency"
	intentGeneral   questionIntent = "general"
)

var (
	weatherCues = []string{
		"weather", "temperature", "forecast", "raining", "rain today",
		"will it rain", "is it hot", "is it cold", "degrees outside",
		"طقس", "الطقس", "الجو", "حرارة", "الحرارة", "درجة الحرارة", "شتي",
		"بتشتي", "مطر", "تمطر", "عم تشتي", "برد برا", "شوب",
		// Whisper often writes طقس as تقس / طئس / طقص; whole words only
		// so "التقسيط" never counts.
		" تقس ", " التقس ", " طئس ", " الطئس ", " طأس ", " الطأس ", " طقص ", " الطقص ",
	}
	timeCues = []string{
		"what time", "time is it", "the time", "what day", "which day",
		"today's date", "the date", "what date", "what is today",
		"قديش الساعة", "قديه الساعة", "شو الساعة", "كم الساعة", "الساعة كم",
		"ما الساعة", "اي يوم", "أي يوم", "شو اليوم", "ما اليوم", "التاريخ",
		"شو التاريخ", "اليوم شو", "ما تاريخ",
	}
	walkingCues = []string{
		"can i walk", "can i go", "can i move", "safe to walk", "safe to go",
		"safe to cross", "road clear", "path clear", "way clear",
		"move forward", "walk forward", "go forward", "keep walking",
		"فيني امشي", "فيني إمشي", "فيي امشي", "بقدر امشي", "بقدر إمشي",
		"اقدر امشي", "أقدر أمشي", "هل استطيع المشي", "هل أستطيع المشي",
		"امشي لقدام", "كمل مشي", "كفي مشي", "الطريق آمن", "الطريق امن",
		"آمن للعبور", "فيني قطع", "فيني اقطع", "الطريق فاضي", "الطريق مفتوح",
	}
	emergencyCues = []string{
		"emergency", "call an ambulance", "ambulance", "i fell", "i'm hurt",
		"i am hurt", "call for help", "sos",
		"طوارئ", "اسعاف", "إسعاف", "النجدة", "وقعت عالأرض", "وقعت على الأرض",
		"انصبت", "تأذيت", "الصليب الأحمر", "الصليب الاحمر",
	}
	// Words that tie a question to the camera image. General questions are
	// only those with none of these.
	visualCues = []string{
		"see", "seen", "front", "ahead", "around", "near me", "this", "that",
		"these", "those", "here", "look", "camera", "picture", "image",
		"color", "colour", "holding", "hand", "left", "right", "behind",
		"room", "table", "door", "wall", "stairs", "floor", "chair", "person",
		"people", "someone", "anyone", "object", "thing", "describe", "find",
		"where is", "where's", "is there", "are there", "how many", "how far",
		"close", "obstacle", "written", "sign", "text",
		// People and things already in view: "What is he doing?" was sent
		// to the text-only general assistant on the TECNO.
		"he", "she", "him", "her", "they", "them", "it", "doing",
		"wearing", "happening", "going on", "look like", "looks like",
		"عم يعمل", "عم تعمل", "عم يعملو", "عم يعملوا", "لابس", "لابسة",
		"شو صاير", "شو عم",
		"شوف", "تشوف", "بتشوف", "شايف", "قدامي", "قدّامي", "امامي", "أمامي",
		"حولي", "حواليي", "هيدا", "هيدي", "هذا", "هذه", "هون", "هنا",
		"الكاميرا", "الصورة", "لون", "بإيدي", "بيدي", "يمين", "يسار", "شمال",
		"خلفي", "ورائي", "وراي", "الغرفة", "طاولة", "باب", "حيط", "حائط",
		"درج", "كرسي", "شخص", "حدا", "اشخاص", "أشخاص", "ناس", "شي", "اشيا",
		"أشياء", "وصف", "وصفلي", "دور", "وين", "في شي", "فيه", "كم", "قديش",
		"بعيد", "قريب", "مكتوب", "لافتة", "يافطة", "عائق",
	}
	generalQuestionStarts = []string{
		"who ", "what is ", "what are ", "what's ", "why ", "how do ",
		"how does ", "how to ", "how can ", "when ", "explain ", "tell me ",
		"define ", "which ", "can you tell ", "do you know ",
		"مين ", "من هو", "من هي", "شو يعني", "ما هو", "ما هي", "ما معنى",
		"ليش ", "لماذا", "كيف ", "كيفية", "امتى ", "متى ", "اشرح", "احكيلي",
		"قلي ", "قللي ", "خبرني", "بتعرف ", "هل تعرف",
	}
)

func normalizedIntentText(question string) string {
	text := strings.ToLower(strings.TrimSpace(question))
	text = strings.NewReplacer("؟", " ", "?", " ", "،", " ", ",", " ", ".", " ", "!", " ").Replace(text)
	return " " + strings.Join(strings.Fields(text), " ") + " "
}

func containsCue(text string, cues []string) bool {
	for _, cue := range cues {
		if isArabicText(cue) {
			if strings.Contains(text, cue) {
				return true
			}
			continue
		}
		// Latin cues match on word boundaries so "rain" never matches
		// "train" and "here" never matches "there".
		if strings.Contains(text, " "+cue+" ") ||
			strings.Contains(text, " "+cue+"s ") ||
			(strings.HasSuffix(cue, " ") && strings.Contains(text, " "+cue)) {
			return true
		}
	}
	return false
}

func isArabicText(value string) bool {
	for _, r := range value {
		if r >= 0x0600 && r <= 0x06FF {
			return true
		}
	}
	return false
}

// classifyQuestion picks the capability for one question. It is
// deterministic and conservative: anything that could concern the camera
// view stays visual.
func classifyQuestion(question string) questionIntent {
	text := normalizedIntentText(question)
	switch {
	case containsCue(text, emergencyCues):
		return intentEmergency
	case containsCue(text, walkingCues):
		return intentWalking
	case containsCue(text, weatherCues):
		return intentWeather
	case containsCue(text, timeCues):
		return intentTimeDate
	case containsCue(text, visualCues):
		return intentVisual
	}
	for _, start := range generalQuestionStarts {
		if strings.HasPrefix(strings.TrimSpace(text)+" ", start) &&
			len(strings.Fields(text)) >= 3 {
			return intentGeneral
		}
	}
	return intentVisual
}

func assistantLocation() *time.Location {
	name := strings.TrimSpace(os.Getenv("MMDB_TIMEZONE"))
	if name == "" {
		name = "Asia/Beirut"
	}
	location, err := time.LoadLocation(name)
	if err != nil {
		return time.UTC
	}
	return location
}

var (
	arabicWeekdays = [...]string{"الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"}
	// Levantine month names, as used in Lebanon.
	arabicMonths = [...]string{"كانون الثاني", "شباط", "آذار", "نيسان", "أيار", "حزيران", "تموز", "آب", "أيلول", "تشرين الأول", "تشرين الثاني", "كانون الأول"}
)

// timeDateAnswer answers from the server clock in the configured zone.
func timeDateAnswer(question string, now time.Time, arabic bool) AssistantProviderAnswer {
	local := now.In(assistantLocation())
	text := normalizedIntentText(question)
	askedDate := strings.Contains(text, "day") || strings.Contains(text, "date") ||
		strings.Contains(text, "يوم") || strings.Contains(text, "تاريخ")
	askedTime := strings.Contains(text, "time") || strings.Contains(text, "الساعة")
	if !askedDate && !askedTime {
		askedTime = true
	}
	parts := []string{}
	if arabic {
		if askedTime {
			hour := local.Hour() % 12
			if hour == 0 {
				hour = 12
			}
			period := "قبل الظهر"
			if local.Hour() >= 12 {
				period = "بعد الظهر"
			}
			if local.Hour() >= 18 {
				period = "مساءً"
			}
			parts = append(parts, "الساعة "+itoa(hour)+":"+twoDigits(local.Minute())+" "+period+".")
		}
		if askedDate {
			parts = append(parts, "اليوم "+arabicWeekdays[local.Weekday()]+" "+itoa(local.Day())+" "+arabicMonths[local.Month()-1]+" "+itoa(local.Year())+".")
		}
	} else {
		if askedTime {
			parts = append(parts, "It is "+local.Format("3:04 PM")+".")
		}
		if askedDate {
			parts = append(parts, "Today is "+local.Format("Monday, January 2, 2006")+".")
		}
	}
	return AssistantProviderAnswer{Answer: strings.Join(parts, " "), Source: "local:clock"}
}

func itoa(value int) string {
	digits := []byte{}
	if value == 0 {
		return "0"
	}
	for value > 0 {
		digits = append([]byte{byte('0' + value%10)}, digits...)
		value /= 10
	}
	return string(digits)
}

func twoDigits(value int) string {
	if value < 10 {
		return "0" + itoa(value)
	}
	return itoa(value)
}

// emergencyAnswer never places a call. It points to the app's SOS control,
// which asks for confirmation before contacting anyone.
func emergencyAnswer(arabic bool) AssistantProviderAnswer {
	if arabic {
		return AssistantProviderAnswer{
			Answer: "إذا كنت بخطر، اضغط زر الطوارئ بالتطبيق لتنبيه الشخص المسؤول عنك، أو اتصل بالصليب الأحمر اللبناني على ١٤٠. أنا ما بتصل بحدا لحالي.",
			Source: "local:emergency",
		}
	}
	return AssistantProviderAnswer{
		Answer: "If you are in danger, press the SOS button in the app to alert your caregiver, or call the Lebanese Red Cross on 140. I do not call anyone by myself.",
		Source: "local:emergency",
	}
}
