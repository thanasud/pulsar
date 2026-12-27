package com.noop.core

import com.noop.ingest.InputTooLargeException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.FileNotFoundException
import java.io.IOException

/** Which cause Kotlin names for a failed import, and that the technical text stays out of the message. */
class ImportFailuresTest {
    @Test fun onlyWhatTheSystemNamedIsClaimed() {
        assertEquals(ImportFailures.Problem.FILE_MISSING, ImportFailures.problem(FileNotFoundException("a.zip")))
        assertEquals(ImportFailures.Problem.FILE_MISSING, ImportFailures.problem(SecurityException()))
        assertEquals(ImportFailures.Problem.TOO_LARGE, ImportFailures.problem(IOException(InputTooLargeException("x"))))
        assertEquals(ImportFailures.Problem.UNKNOWN, ImportFailures.problem(IOException("broken")))
    }

    @Test fun theLogGetsTheKindOfErrorAndNoFileName() {
        val s = ImportFailures.of("Nutrition CSV", ImportFailures.Source.NUTRITION, FileNotFoundException("anna.csv"))
        assertTrue(s.failed)
        assertFalse(s.message.contains("anna"))
        assertEquals("FileNotFoundException", s.logDetail)
    }

    @Test fun theCoresWordsAreShownAndItsDetailIsLogged() {
        val answer = JSONObject().put("error", "wrongFile").put("message", "Not a WHOOP export.").put("detail", "no zip")
        val s = CoreImport.failure(answer, "WHOOP", CoreImport.Kind.WHOOP)
        assertEquals("Not a WHOOP export.", s.message)
        assertEquals("wrongFile (no zip)", s.logDetail)
    }
}
