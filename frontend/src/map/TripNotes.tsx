import { useState } from 'react'
import { tripEdits } from '../api.ts'
import { useEdit } from '../useEdit.ts'
import styles from './TripNotes.module.css'

export const NOTES_MAX = 10000

/** The owner's own notes on a trip. Private: share links never include them. */
export default function TripNotes({ tripId, notes }: { tripId: string; notes: string | null }) {
  const edit = useEdit()
  const [draft, setDraft] = useState<string | null>(null) // null: not editing

  const save = () =>
    edit.mutate(() => tripEdits.setNotes(tripId, draft!.trim() || null), { onSuccess: () => setDraft(null) })

  return (
    <section className={styles.notes} aria-labelledby="trip-notes">
      <div className={styles.heading}>
        <h3 id="trip-notes">Notes</h3>
        {draft === null && (
          <button className="small" onClick={() => setDraft(notes ?? '')}>{notes ? 'Edit' : 'Add notes'}</button>
        )}
      </div>
      {draft === null ? (
        notes ? <p className={styles.text}>{notes}</p> : <p className={styles.muted}>No notes yet. Only you can see them.</p>
      ) : (
        <form onSubmit={(e) => { e.preventDefault(); save() }}>
          <textarea
            aria-label="Trip notes" rows={5} maxLength={NOTES_MAX} autoFocus
            placeholder="Where you stayed, what you ate, what to remember…"
            value={draft} onChange={(e) => setDraft(e.target.value)}
          />
          <div className={styles.actions}>
            <button type="submit" className="primary" disabled={edit.isPending}>Save</button>
            <button type="button" disabled={edit.isPending} onClick={() => setDraft(null)}>Cancel</button>
            <span className={styles.muted}>Only you can see these. Share links never include them.</span>
          </div>
        </form>
      )}
      {edit.error && <p role="alert" className={styles.error}>{edit.error.message}</p>}
    </section>
  )
}
