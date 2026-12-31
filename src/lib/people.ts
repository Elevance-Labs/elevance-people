import type { DirectoryEntry } from './types'

type Described = Partial<Pick<DirectoryEntry, 'job_title' | 'designation'>>

/** What someone does: their job title, else (none set) their designation. */
export const titleOf = (p: Described | null | undefined): string | null => p?.job_title || p?.designation || null

/** Job title and designation (the level), where both matter: ratings, HR. */
export const titleAndLevel = (p: Described | null | undefined): string =>
  [...new Set([p?.job_title, p?.designation])].filter(Boolean).join(' · ')
