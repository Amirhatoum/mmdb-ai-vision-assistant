// Dashboard language: English or Arabic (right to left). The choice is kept
// in this browser only. Text is written next to its translation, t('Sign
// in', 'تسجيل الدخول'), so a new label cannot ship without its Arabic.

export type Language = 'en' | 'ar'

const storageKey = 'mmdb.dashboard.language'

function stored(): Language {
  try {
    return window.localStorage.getItem(storageKey) === 'ar' ? 'ar' : 'en'
  } catch {
    return 'en'
  }
}

let current: Language = typeof window === 'undefined' ? 'en' : stored()

export function language(): Language {
  return current
}

export function isArabic(): boolean {
  return current === 'ar'
}

/** Applies [next] to the page (lang, dir) and remembers it in this browser. */
export function setLanguage(next: Language) {
  current = next
  try {
    window.localStorage.setItem(storageKey, next)
  } catch {
    // private window: the choice lasts until the page is closed
  }
  applyDocumentLanguage()
}

export function applyDocumentLanguage() {
  if (typeof document === 'undefined') return
  document.documentElement.lang = current
  document.documentElement.dir = current === 'ar' ? 'rtl' : 'ltr'
}

export function t(english: string, arabic: string): string {
  return current === 'ar' ? arabic : english
}

/** Dates and times in the dashboard language. */
export function localTime(date: Date): string {
  return date.toLocaleString(current === 'ar' ? 'ar-LB' : undefined)
}
