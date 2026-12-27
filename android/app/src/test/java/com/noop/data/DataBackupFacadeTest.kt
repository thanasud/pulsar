package com.noop.data

import com.noop.core.BackupFailures
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/**
 * Fork (DX23876), Android without Room: the classic backup screens go through the core (`CoreBackup`), and the
 * core words its result codes. The archive checks themselves are the Swift `BackupArchive`'s
 * and are tested there (`BackupArchiveTests`).
 */
class DataBackupFacadeTest {
    @Test
    fun theRestoreCeilingIsTheCoresFiveGibibytes() {
        assertEquals(5L * 1024 * 1024 * 1024, DataBackup.MAX_BACKUP_SQLITE_BYTES)
    }

    @Test
    fun aFailureIsNamedByItsKindAndNeverByItsMessage() {
        // The words for a code are the core's (`ImportProblemTextTests` and `BackupProblemTextTests` there).
        assertEquals("write:IOException", BackupFailures.code(java.io.IOException("/storage/anna.noopbak")))
        assertFalse(BackupFailures.text("write:EIO", restoring = false).contains("EIO"))
        assertFalse(BackupFailures.text("importFailed:EIO", restoring = true).contains("EIO"))
    }
}
