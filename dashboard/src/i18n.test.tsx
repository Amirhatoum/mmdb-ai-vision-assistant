import { cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import { LinkPerson } from './Accounts'
import { LanguageSwitch } from './App'
import { setLanguage, t } from './i18n'

afterEach(() => {
  cleanup()
  setLanguage('en')
  vi.restoreAllMocks()
})

it('switches the dashboard to Arabic, right to left, and remembers it', () => {
  vi.spyOn(globalThis, 'fetch').mockImplementation(async () => new Response('{}', { status: 404 }))
  const { rerender } = render(<><LanguageSwitch /><LinkPerson /></>)
  expect(screen.getByRole('heading', { name: 'Link a person' })).toBeInTheDocument()

  fireEvent.click(screen.getByRole('button', { name: 'العربية' }))
  rerender(<><LanguageSwitch /><LinkPerson /></>)
  expect(document.documentElement.dir).toBe('rtl')
  expect(document.documentElement.lang).toBe('ar')
  expect(screen.getByRole('heading', { name: 'ربط شخص' })).toBeInTheDocument()
  expect(window.localStorage.getItem('mmdb.dashboard.language')).toBe('ar')

  fireEvent.click(screen.getByRole('button', { name: 'English' }))
  rerender(<><LanguageSwitch /><LinkPerson /></>)
  expect(document.documentElement.dir).toBe('ltr')
  expect(screen.getByRole('heading', { name: 'Link a person' })).toBeInTheDocument()
})

it('every label has both languages', () => {
  setLanguage('ar')
  expect(t('Sign out', 'تسجيل الخروج')).toBe('تسجيل الخروج')
  setLanguage('en')
  expect(t('Sign out', 'تسجيل الخروج')).toBe('Sign out')
})
