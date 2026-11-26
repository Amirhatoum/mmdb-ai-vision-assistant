# Real sign photographs: how to add and evaluate them

The important-sign feature (`backend/sign_alerts.go`) has only been measured
on rendered signs. Real photographs are needed before it can be called
validated. This folder describes how to supply them; the photos themselves
stay **outside Git** (the repository ignores `datasets/`).

## Where to put the photos

```
MMDB-Claude/
  datasets/
    signs/
      labels.csv
      exit_lobby_day.jpg
      exit_lobby_night.jpg
      no_entry_corridor_angle.jpg
      room_204_far.jpg
      ...
```

Any file names work; JPEG or PNG. Phone camera photos are ideal: take them
the way a blind user would hold the phone (chest height, not perfectly
aligned).

## labels.csv

One row per photo. Copy `labels_template.csv` from this folder.

| Column | Meaning |
| --- | --- |
| `file` | File name inside `datasets/signs/` |
| `text` | The words exactly as printed on the sign (Arabic and/or English) |
| `kind` | One of `exit`, `emergency_exit`, `entrance`, `no_entry`, `no_pedestrians`, `stop`, `caution`, `room`, or empty for a sign that must **not** be announced (toilets, shop names, posters) |
| `condition` | Free label used to group results, e.g. `day`, `night`, `blur`, `angle`, `far`, `near` |

Include some non-signs (empty `kind`): they measure false alarms.

### Suggested coverage (about 60 photos)

| Kind | Examples | Photos |
| --- | --- | --- |
| exit / emergency_exit | EXIT, خروج, مخرج, مخرج طوارئ, green running-man signs with text | 12 |
| entrance | ENTRANCE, دخول, مدخل | 6 |
| no_entry | NO ENTRY, ممنوع الدخول, staff only | 6 |
| no_pedestrians | NO PEDESTRIANS, ممنوع مرور المشاة | 4 |
| stop / caution | STOP, قف, CAUTION, انتبه, تحذير, wet floor | 8 |
| room | Room 204, غرفة ١٠٥, office numbers | 8 |
| directions | any of the above with an arrow or يمين / يسار | 6 |
| not a sign | toilets, café menu, posters, car-park text | 10 |

For each sign, try to vary: daylight vs dim light, straight vs at an angle,
near (1 m) vs far (4–6 m), and one slightly blurred shot.

Symbol-only signs (a pictogram with no words) cannot be read by OCR. They are
out of scope until a visual classifier is trained and validated on them.

## Running the evaluation

```powershell
docker cp tools/evaluate_sign_ocr.py mmdb-vision-ai-service-1:/tmp/
docker cp datasets/signs mmdb-vision-ai-service-1:/tmp/signs
docker exec mmdb-vision-ai-service-1 python /tmp/evaluate_sign_ocr.py --photos /tmp/signs --output /tmp/sign_photos.json
docker cp mmdb-vision-ai-service-1:/tmp/sign_photos.json datasets/sign_photos.json
```

Then score the readings with the production rules:

```powershell
cd backend
$env:MMDB_SIGN_EVAL = "..\datasets\sign_photos.json"; go test -run TestSignEvaluation -v
```

The table it prints (correct / missed / wrong kind / false alarm per
condition) goes into `docs/FINAL_ACCEPTANCE_MATRIX.md`. Delete the copied
photos from the container afterwards:

```powershell
docker exec mmdb-vision-ai-service-1 rm -rf /tmp/signs /tmp/sign_photos.json
```
