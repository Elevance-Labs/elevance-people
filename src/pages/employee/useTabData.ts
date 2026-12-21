import { useCallback, useEffect, useState } from 'react'
import type { Employee } from '../../lib/types'

// What every tab of an employee record gets: whose it is, their current
// manager in the org chart, and names from the directory.
export interface TabProps {
  employee: Employee
  managerId: string | null
  nameOf: (id: string | null) => string
}

// A query's rows, or its error thrown for useTabData to show.
export async function read<T>(query: PromiseLike<{ data: unknown; error: { message: string } | null }>) {
  const { data, error } = await query
  if (error) throw new Error(error.message)
  return data as T
}

/**
 * Loads a tab's data when it opens, and again when `load` changes (wrap it in
 * useCallback) or on `reload`. An answer that arrives after either is dropped.
 */
export function useTabData<T>(load: () => Promise<T>) {
  const [state, setState] = useState<{ data: T | null; error: string | null }>({ data: null, error: null })
  const [version, setVersion] = useState(0)

  useEffect(() => {
    let current = true
    load().then(
      (data) => current && setState({ data, error: null }),
      (e: Error) => current && setState({ data: null, error: e.message }),
    )
    return () => {
      current = false
    }
  }, [load, version])

  const reload = useCallback(() => setVersion((v) => v + 1), [])
  return { ...state, reload }
}
