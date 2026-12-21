import { useSyncExternalStore } from 'react'

const KEY = 'el-people:money-hidden'
const listeners = new Set<() => void>()
// Storage can be refused (private windows); the choice then lasts the visit.
let unsaved = false

function read() {
  try {
    return window.localStorage.getItem(KEY) === '1'
  } catch {
    return unsaved
  }
}

function subscribe(listener: () => void) {
  listeners.add(listener)
  // Another tab's change arrives as a storage event.
  window.addEventListener('storage', listener)
  return () => {
    listeners.delete(listener)
    window.removeEventListener('storage', listener)
  }
}

function toggle() {
  const next = !read()
  unsaved = next
  try {
    window.localStorage.setItem(KEY, next ? '1' : '0')
  } catch {
    // Kept in `unsaved` instead.
  }
  listeners.forEach((listener) => listener())
}

/**
 * Whether amounts of money are blurred (the eye in the header), and a way to
 * flip it. Remembered in the browser. For a shared screen or someone looking
 * over a shoulder: it hides nothing from the person signed in.
 */
export function useMoneyHidden(): [boolean, () => void] {
  return [useSyncExternalStore(subscribe, read), toggle]
}
