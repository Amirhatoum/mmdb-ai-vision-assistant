package main

import (
	"fmt"
	"sort"
	"strings"
	"time"
)

// Local answers are built only from fresh YOLO detections of the 80 COCO
// classes the general model was trained on. They never infer spatial
// relations ("on the table"), safety, or classes outside that list.

const (
	localAnswerMinimumConfidence  = 0.35
	localAnswerUncertainBelow     = 0.55
	localAnswerMaximumClassGroups = 6
)

type objectLabel struct{ singular, plural, arabic, arabicPlural string }

var cocoLabels = map[string]objectLabel{
	"person":         {"person", "people", "شخص", "أشخاص"},
	"bicycle":        {"bicycle", "bicycles", "دراجة هوائية", "دراجات هوائية"},
	"car":            {"car", "cars", "سيارة", "سيارات"},
	"motorcycle":     {"motorcycle", "motorcycles", "دراجة نارية", "دراجات نارية"},
	"airplane":       {"airplane", "airplanes", "طائرة", "طائرات"},
	"bus":            {"bus", "buses", "حافلة", "حافلات"},
	"train":          {"train", "trains", "قطار", "قطارات"},
	"truck":          {"truck", "trucks", "شاحنة", "شاحنات"},
	"boat":           {"boat", "boats", "قارب", "قوارب"},
	"traffic light":  {"traffic light", "traffic lights", "إشارة مرور", "إشارات مرور"},
	"fire hydrant":   {"fire hydrant", "fire hydrants", "صنبور إطفاء", "صنابير إطفاء"},
	"stop sign":      {"stop sign", "stop signs", "لافتة توقف", "لافتات توقف"},
	"parking meter":  {"parking meter", "parking meters", "عداد موقف", "عدادات مواقف"},
	"bench":          {"bench", "benches", "مقعد", "مقاعد"},
	"bird":           {"bird", "birds", "طائر", "طيور"},
	"cat":            {"cat", "cats", "قطة", "قطط"},
	"dog":            {"dog", "dogs", "كلب", "كلاب"},
	"horse":          {"horse", "horses", "حصان", "أحصنة"},
	"sheep":          {"sheep", "sheep", "خروف", "خراف"},
	"cow":            {"cow", "cows", "بقرة", "أبقار"},
	"elephant":       {"elephant", "elephants", "فيل", "فيلة"},
	"bear":           {"bear", "bears", "دب", "دببة"},
	"zebra":          {"zebra", "zebras", "حمار وحشي", "حمير وحشية"},
	"giraffe":        {"giraffe", "giraffes", "زرافة", "زرافات"},
	"backpack":       {"backpack", "backpacks", "حقيبة ظهر", "حقائب ظهر"},
	"umbrella":       {"umbrella", "umbrellas", "مظلة", "مظلات"},
	"handbag":        {"handbag", "handbags", "حقيبة يد", "حقائب يد"},
	"tie":            {"tie", "ties", "ربطة عنق", "ربطات عنق"},
	"suitcase":       {"suitcase", "suitcases", "حقيبة سفر", "حقائب سفر"},
	"frisbee":        {"frisbee", "frisbees", "صحن طائر", "صحون طائرة"},
	"skis":           {"pair of skis", "pairs of skis", "زلاجة", "زلاجات"},
	"snowboard":      {"snowboard", "snowboards", "لوح تزلج", "ألواح تزلج"},
	"sports ball":    {"ball", "balls", "كرة", "كرات"},
	"kite":           {"kite", "kites", "طائرة ورقية", "طائرات ورقية"},
	"baseball bat":   {"baseball bat", "baseball bats", "مضرب بيسبول", "مضارب بيسبول"},
	"baseball glove": {"baseball glove", "baseball gloves", "قفاز بيسبول", "قفازات بيسبول"},
	"skateboard":     {"skateboard", "skateboards", "لوح تزلج بعجلات", "ألواح تزلج بعجلات"},
	"surfboard":      {"surfboard", "surfboards", "لوح ركوب الأمواج", "ألواح ركوب الأمواج"},
	"tennis racket":  {"tennis racket", "tennis rackets", "مضرب تنس", "مضارب تنس"},
	"bottle":         {"bottle", "bottles", "زجاجة", "زجاجات"},
	"wine glass":     {"glass", "glasses", "كأس", "كؤوس"},
	"cup":            {"cup", "cups", "كوب", "أكواب"},
	"fork":           {"fork", "forks", "شوكة", "شوك"},
	"knife":          {"knife", "knives", "سكين", "سكاكين"},
	"spoon":          {"spoon", "spoons", "ملعقة", "ملاعق"},
	"bowl":           {"bowl", "bowls", "وعاء", "أوعية"},
	"banana":         {"banana", "bananas", "موزة", "موز"},
	"apple":          {"apple", "apples", "تفاحة", "تفاح"},
	"sandwich":       {"sandwich", "sandwiches", "شطيرة", "شطائر"},
	"orange":         {"orange", "oranges", "برتقالة", "برتقال"},
	"broccoli":       {"piece of broccoli", "pieces of broccoli", "قطعة بروكلي", "قطع بروكلي"},
	"carrot":         {"carrot", "carrots", "جزرة", "جزر"},
	"hot dog":        {"hot dog", "hot dogs", "نقانق", "نقانق"},
	"pizza":          {"pizza", "pizzas", "بيتزا", "بيتزا"},
	"donut":          {"donut", "donuts", "كعكة دونات", "كعكات دونات"},
	"cake":           {"cake", "cakes", "كعكة", "كعك"},
	"chair":          {"chair", "chairs", "كرسي", "كراسي"},
	"couch":          {"couch", "couches", "كنبة", "كنبات"},
	"potted plant":   {"potted plant", "potted plants", "نبتة", "نباتات"},
	"bed":            {"bed", "beds", "سرير", "أسرّة"},
	"dining table":   {"table", "tables", "طاولة", "طاولات"},
	"toilet":         {"toilet", "toilets", "مرحاض", "مراحيض"},
	"tv":             {"TV", "TVs", "تلفاز", "أجهزة تلفاز"},
	"laptop":         {"laptop", "laptops", "حاسوب محمول", "حواسيب محمولة"},
	"mouse":          {"computer mouse", "computer mice", "فأرة حاسوب", "فئران حاسوب"},
	"remote":         {"remote control", "remote controls", "جهاز تحكم", "أجهزة تحكم"},
	"keyboard":       {"keyboard", "keyboards", "لوحة مفاتيح", "لوحات مفاتيح"},
	"cell phone":     {"phone", "phones", "هاتف", "هواتف"},
	"microwave":      {"microwave", "microwaves", "ميكروويف", "أجهزة ميكروويف"},
	"oven":           {"oven", "ovens", "فرن", "أفران"},
	"toaster":        {"toaster", "toasters", "محمصة", "محامص"},
	"sink":           {"sink", "sinks", "مغسلة", "مغاسل"},
	"refrigerator":   {"refrigerator", "refrigerators", "ثلاجة", "ثلاجات"},
	"book":           {"book", "books", "كتاب", "كتب"},
	"clock":          {"clock", "clocks", "ساعة", "ساعات"},
	"vase":           {"vase", "vases", "مزهرية", "مزهريات"},
	"scissors":       {"pair of scissors", "pairs of scissors", "مقص", "مقصات"},
	"teddy bear":     {"teddy bear", "teddy bears", "دبدوب", "دباديب"},
	"hair drier":     {"hair dryer", "hair dryers", "مجفف شعر", "مجففات شعر"},
	"toothbrush":     {"toothbrush", "toothbrushes", "فرشاة أسنان", "فراشي أسنان"},
	// Extended vocabulary (YOLOE, every other frame): things COCO lacks.
	"dumbbell":        {"dumbbell", "dumbbells", "دمبل", "دمبلات"},
	"door":            {"door", "doors", "باب", "أبواب"},
	"stairs":          {"stairs", "stairs", "درج", "أدراج"},
	"shelf":           {"shelf", "shelves", "رف", "رفوف"},
	"cabinet":         {"cabinet", "cabinets", "خزانة", "خزائن"},
	"window":          {"window", "windows", "شباك", "شبابيك"},
	"trash can":       {"trash can", "trash cans", "سلة زبالة", "سلال زبالة"},
	"cardboard box":   {"box", "boxes", "كرتونة", "كراتين"},
	"lamp":            {"lamp", "lamps", "لمبة", "لمبات"},
	"fan":             {"fan", "fans", "مروحة", "مراوح"},
	"mirror":          {"mirror", "mirrors", "مراية", "مرايات"},
	"desk":            {"desk", "desks", "مكتب", "مكاتب"},
	"wardrobe":        {"wardrobe", "wardrobes", "خزانة تياب", "خزائن تياب"},
	"washing machine": {"washing machine", "washing machines", "غسالة", "غسالات"},
	"stove":           {"stove", "stoves", "غاز", "غازات"},
	"pillar":          {"pillar", "pillars", "عمود", "أعمدة"},
	"traffic cone":    {"traffic cone", "traffic cones", "قمع مروري", "أقماع مرورية"},
	"shoe":            {"shoe", "shoes", "صباط", "صبابيط"},
	"keys":            {"keys", "keys", "مفاتيح", "مفاتيح"},
	"wallet":          {"wallet", "wallets", "جزدان", "جزادين"},
	"glasses":         {"glasses", "glasses", "نضارات", "نضارات"},
	"pillow":          {"pillow", "pillows", "مخدة", "مخدات"},
	"plate":           {"plate", "plates", "صحن", "صحون"},
}

// Classes only the open-vocabulary search (YOLOE) knows; questions about
// them are answered by an on-demand search, not the continuous detector.
var extendedVocabulary = map[string]bool{
	"dumbbell": true, "door": true, "stairs": true, "shelf": true, "cabinet": true,
	"window": true, "trash can": true, "cardboard box": true, "lamp": true, "fan": true,
	"mirror": true, "desk": true, "wardrobe": true, "washing machine": true, "stove": true,
	"pillar": true, "traffic cone": true, "shoe": true, "keys": true, "wallet": true,
	"glasses": true, "pillow": true, "plate": true,
}

// Spoken words, including common Lebanese forms, mapped to COCO classes.
var questionObjectTerms = map[string]string{
	"person": "person", "people": "person", "someone": "person", "anyone": "person",
	"man": "person", "woman": "person", "chair": "chair", "chairs": "chair",
	"table": "dining table", "tables": "dining table", "laptop": "laptop",
	"computer": "laptop", "phone": "cell phone", "mobile": "cell phone",
	"car": "car", "cars": "car", "bicycle": "bicycle", "bike": "bicycle",
	"cup": "cup", "mug": "cup", "bottle": "bottle", "book": "book",
	"books": "book", "dog": "dog", "cat": "cat", "tv": "tv",
	"television": "tv", "couch": "couch", "sofa": "couch", "bed": "bed",
	"keyboard": "keyboard", "backpack": "backpack", "bag": "backpack",
	"شخص": "person", "أشخاص": "person", "حدا": "person", "ناس": "person",
	"رجل": "person", "امرأة": "person", "كرسي": "chair", "كراسي": "chair",
	"طاولة": "dining table", "طربيزة": "dining table", "لابتوب": "laptop",
	"حاسوب": "laptop", "كمبيوتر": "laptop", "هاتف": "cell phone",
	"تلفون": "cell phone", "تليفون": "cell phone", "موبايل": "cell phone",
	"جوال": "cell phone", "سيارة": "car", "سيارات": "car", "دراجة": "bicycle",
	"بسكليت": "bicycle", "كوب": "cup", "كباية": "cup", "فنجان": "cup",
	"زجاجة": "bottle", "قنينة": "bottle", "قزازة": "bottle", "كتاب": "book",
	"كتب": "book", "كلب": "dog", "قطة": "cat", "بسة": "cat", "تلفزيون": "tv",
	"تلفاز": "tv", "شاشة": "tv", "كنبة": "couch", "سرير": "bed",
	"شنطة": "backpack", "حقيبة": "backpack",
	"bench": "bench", "مقعد": "bench", "fridge": "refrigerator",
	"refrigerator": "refrigerator", "براد": "refrigerator", "ثلاجة": "refrigerator",
	"تلاجة": "refrigerator", "dumbbell": "dumbbell", "dumbbells": "dumbbell",
	"weights": "dumbbell", "دمبل": "dumbbell", "دمبلز": "dumbbell", "دنبل": "dumbbell",
	"door": "door", "باب": "door", "stairs": "stairs", "درج": "stairs", "درجات": "stairs",
	"shelf": "shelf", "رف": "shelf", "cabinet": "cabinet", "خزانة": "cabinet",
	"window": "window", "شباك": "window", "نافذة": "window", "trash": "trash can",
	"bin": "trash can", "زبالة": "trash can", "box": "cardboard box", "كرتونة": "cardboard box",
	"lamp": "lamp", "لمبة": "lamp", "fan": "fan", "مروحة": "fan", "mirror": "mirror",
	"مراية": "mirror", "مرآة": "mirror", "desk": "desk", "مكتب": "desk",
	"wardrobe": "wardrobe", "washing": "washing machine", "غسالة": "washing machine",
	"stove": "stove", "غاز": "stove", "pillar": "pillar", "عمود": "pillar",
	"cone": "traffic cone", "shoe": "shoe", "shoes": "shoe", "صباط": "shoe", "كندرة": "shoe",
	"keys": "keys", "key": "keys", "مفاتيح": "keys", "مفتاح": "keys", "wallet": "wallet",
	"مفاتيحي": "keys", "مفتاحي": "keys", "جزداني": "wallet", "محفظتي": "wallet",
	"نضاراتي": "glasses", "نظاراتي": "glasses", "نضارتي": "glasses",
	"جزدان": "wallet", "محفظة": "wallet", "glasses": "glasses", "نضارات": "glasses",
	"نظارات": "glasses", "نضارة": "glasses", "pillow": "pillow", "مخدة": "pillow",
	// Kitchen things named by Gemini or asked about ("وين الصحن والملعقة").
	"plate": "plate", "plates": "plate", "dish": "plate", "صحن": "plate", "صحون": "plate",
	"سحن": "plate", "spoon": "spoon", "spoons": "spoon", "ملعقة": "spoon", "ملعقه": "spoon",
	"معلقة": "spoon", "ملاعق": "spoon", "fork": "fork", "forks": "fork", "شوكة": "fork",
	"knife": "knife", "knives": "knife", "سكين": "knife", "سكينة": "knife",
	"bowl": "bowl", "bowls": "bowl", "وعاء": "bowl", "زبدية": "bowl", "جاط": "bowl",
}

// Everyday objects the general detector was never trained to recognise.
var unsupportedObjectTerms = map[string][2]string{
	"wall": {"walls", "الجدران"},
	"حيط":  {"walls", "الجدران"}, "حائط": {"walls", "الجدران"},
	"pothole": {"potholes", "الحفر"}, "حفرة": {"potholes", "الحفر"},
}

// Short on purpose: a long sentence here was hard to interrupt. It still
// says to take care, because "nothing recognised" never means "clear".
const (
	nothingSeenEnglish = "I don't recognise anything in front of you. Take care."
	nothingSeenArabic  = "ما عم بعرف شي قدامك. انتبه."
)

type detectionGroup struct {
	class      string
	count      int
	confidence float64
	box        *BoundingBox
}

func groupedFreshDetections(snapshot assistantSnapshot, now time.Time) []detectionGroup {
	if snapshot.detectionsAt.IsZero() ||
		now.Sub(snapshot.detectionsAt) > assistantDetectionMaxAge ||
		snapshot.detectionsAt.After(now.Add(2*time.Second)) {
		return nil
	}
	groups := map[string]*detectionGroup{}
	for _, item := range snapshot.detections.Objects {
		if item.Confidence < localAnswerMinimumConfidence {
			continue
		}
		if item.Kind != "" && item.Kind != "object" {
			continue
		}
		class := strings.ToLower(strings.TrimSpace(item.Name))
		group, ok := groups[class]
		if !ok {
			group = &detectionGroup{class: class}
			groups[class] = group
		}
		group.count++
		if item.Confidence > group.confidence {
			group.confidence = item.Confidence
			group.box = item.Box
		}
	}
	result := make([]detectionGroup, 0, len(groups))
	for _, group := range groups {
		result = append(result, *group)
	}
	sort.Slice(result, func(i, j int) bool {
		if result[i].confidence != result[j].confidence {
			return result[i].confidence > result[j].confidence
		}
		return result[i].class < result[j].class
	})
	return result
}

func labelFor(class string) objectLabel {
	if label, ok := cocoLabels[class]; ok {
		return label
	}
	// Unknown model labels are spoken as-is in both languages rather than
	// guessed; the release model is the 80-class COCO detector.
	return objectLabel{class, class, class, class}
}

func englishArticle(word string) string {
	if word == "" {
		return ""
	}
	// Always-plural things: "keys", "glasses", "stairs" (not "a keys").
	if label, ok := cocoLabels[word]; ok && label.singular == label.plural && strings.HasSuffix(word, "s") {
		return word
	}
	switch strings.ToLower(word[:1]) {
	case "a", "e", "i", "o", "u":
		return "an " + word
	}
	return "a " + word
}

func describeGroup(group detectionGroup, arabic bool) string {
	label := labelFor(group.class)
	direction := directionForBox(group.box, arabic)
	uncertain := group.confidence < localAnswerUncertainBelow
	if arabic {
		phrase := label.arabic
		if group.count > 1 {
			phrase = fmt.Sprintf("%d %s", group.count, label.arabicPlural)
		}
		if uncertain {
			phrase = "ربما " + phrase
		}
		return phrase + direction
	}
	phrase := englishArticle(label.singular)
	if group.count > 1 {
		phrase = fmt.Sprintf("%d %s", group.count, label.plural)
	}
	if uncertain {
		phrase = "possibly " + phrase
	}
	return phrase + direction
}

func joinNatural(parts []string, arabic bool) string {
	if arabic {
		return strings.Join(parts, "، و")
	}
	switch len(parts) {
	case 0:
		return ""
	case 1:
		return parts[0]
	case 2:
		return parts[0] + " and " + parts[1]
	}
	return strings.Join(parts[:len(parts)-1], ", ") + ", and " + parts[len(parts)-1]
}

func questionTokens(question string) []string {
	cleaned := strings.Map(func(r rune) rune {
		switch r {
		case '?', '؟', '.', ',', '،', '!', ':', ';', '"', '\'':
			return ' '
		}
		return r
	}, strings.ToLower(question))
	return strings.Fields(cleaned)
}

func stripArabicDefinite(token string) string {
	for _, prefix := range []string{"وال", "بال", "لل", "ال"} {
		if strings.HasPrefix(token, prefix) && len([]rune(token)) > len([]rune(prefix))+1 {
			return strings.TrimPrefix(token, prefix)
		}
	}
	return token
}

// presenceQuestion reports whether the question asks if a specific object
// is visible ("is there a laptop", "في كرسي؟", "هل ترى سيارة").
func presenceQuestion(question string) bool {
	normalized := strings.ToLower(strings.TrimSpace(question))
	for _, cue := range []string{
		"is there", "are there", "do you see", "can you see a", "can you see an",
		"any ", "هل يوجد", "هل هناك", "هل ترى", "هل تشوف", "شايف", "بتشوف",
		"في شي", "فيه ",
	} {
		if strings.Contains(normalized, cue) {
			return true
		}
	}
	return strings.HasPrefix(normalized, "في ")
}

func relationQuestion(question string) bool {
	normalized := strings.ToLower(question)
	for _, cue := range []string{" on the ", " on top", " under ", " inside ", "على ال", "فوق", "تحت", "جوا"} {
		if strings.Contains(normalized, cue) {
			return true
		}
	}
	return false
}

func targetedObject(question string) (class string, unsupported [2]string, found bool, isUnsupported bool) {
	for _, token := range questionTokens(question) {
		for _, candidate := range []string{token, stripArabicDefinite(token)} {
			if mapped, ok := questionObjectTerms[candidate]; ok {
				return mapped, [2]string{}, true, false
			}
			if words, ok := unsupportedObjectTerms[candidate]; ok {
				return "", words, true, true
			}
		}
	}
	return "", [2]string{}, false, false
}

func localObjectAnswer(query AssistantQuery, groups []detectionGroup) string {
	arabic := query.Language == "ar"

	if presenceQuestion(query.Question) {
		if class, unsupported, found, isUnsupported := targetedObject(query.Question); found {
			if isUnsupported {
				if arabic {
					return "كاشف الأجسام الحالي غير مدرّب على تمييز " + unsupported[1] + "، لذلك لا أستطيع التأكد. اسأل شخصاً قريباً إذا كان الأمر مهماً."
				}
				return "The current object detector is not trained to recognise " + unsupported[0] + ", so I cannot tell. Ask someone nearby if it matters."
			}
			for _, group := range groups {
				if group.class == class {
					if arabic {
						return "نعم، أرى " + describeGroup(group, true) + "."
					}
					return "Yes, I can see " + describeGroup(group, false) + "."
				}
			}
			label := labelFor(class)
			if arabic {
				return "لا أرى " + label.arabic + " في أحدث صورة. قد يكون خارج مجال الكاميرا أو غير واضح."
			}
			return "I don't see " + englishArticle(label.singular) + " in the latest frame. It may be outside the camera view or not clear enough."
		}
	}

	if len(groups) == 0 {
		if arabic {
			return nothingSeenArabic
		}
		return nothingSeenEnglish
	}

	limited := groups
	if len(limited) > localAnswerMaximumClassGroups {
		limited = limited[:localAnswerMaximumClassGroups]
	}
	parts := make([]string, 0, len(limited))
	for _, group := range limited {
		parts = append(parts, describeGroup(group, arabic))
	}
	answer := "I can see " + joinNatural(parts, false) + "."
	if arabic {
		answer = "أرى " + joinNatural(parts, true) + "."
	}
	if relationQuestion(query.Question) {
		if arabic {
			answer += " لا أستطيع التأكد من مواضع الأشياء بالنسبة لبعضها، مثل ما فوق الطاولة."
		} else {
			answer += " I can't confirm how objects are placed relative to each other, such as what is on a table."
		}
	}
	return answer
}
