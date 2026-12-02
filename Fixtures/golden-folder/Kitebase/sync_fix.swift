// Handles E_SYNC_409 by keeping both versions of a note instead of crashing.
func resolveConflict(local: Note, remote: Note) -> [Note] {
    guard local.version != remote.version else { return [local] }
    return [local, remote.asConflictCopy()]
}
