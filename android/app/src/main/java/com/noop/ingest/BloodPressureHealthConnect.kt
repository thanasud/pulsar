package com.noop.ingest

import android.content.Context
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.BloodPressureRecord
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import com.noop.core.CoreBloodPressure
import com.noop.ui.NoopPrefs
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/**
 * Blood pressure from Health Connect into the health records, read only (iOS `BloodPressureImport`). It has a switch of
 * its own on the Health records page and asks for its permission there, so it is no [HealthConnectImporter.ImportType]:
 * the general import never asks for it and never reads it.
 */
object BloodPressureHealthConnect {
    private const val PREF_ON = "labbook.bloodPressure.fromHealth"
    private val READ: String = HealthPermission.getReadPermission(BloodPressureRecord::class)
    /** With the history permission, as the general import asks for it: without it only the last 30 days are handed out. */
    val REQUEST: Set<String> = setOf(READ, HealthConnectImporter.HISTORY_PERMISSION)

    sealed interface Outcome {
        data class Read(val count: Int, val changed: Boolean) : Outcome
        /** Health Connect says it, unlike Apple Health: NOOP may not read blood pressure. */
        data object NoAccess : Outcome
        data object Failed : Outcome
    }

    fun isAvailable(context: Context): Boolean = runCatching { HealthConnectImporter.sdkStatus(context) }.getOrNull() == HealthConnectClient.SDK_AVAILABLE
    fun isOn(context: Context): Boolean = NoopPrefs.of(context).getBoolean(PREF_ON, false)
    fun setOn(context: Context, on: Boolean) { NoopPrefs.of(context).edit().putBoolean(PREF_ON, on).apply() }

    /** Brings the records up to date with Health Connect, deletions included. A read that failed changes nothing. */
    suspend fun refresh(context: Context): Outcome {
        val zone = ZoneId.systemDefault()
        val records = ArrayList<CoreBloodPressure.Record>()
        val from: String = try {
            val client = HealthConnectImporter.client(context)
            val granted = client.permissionController.getGrantedPermissions()
            if (READ !in granted) return Outcome.NoAccess
            // Without the history permission older records are withheld, not gone: only the days read are replaced.
            val start = if (HealthConnectImporter.HISTORY_PERMISSION in granted) null else LocalDate.now(zone).minusDays(29)
            val filter = TimeRangeFilter.after(start?.atStartOfDay(zone)?.toInstant() ?: Instant.EPOCH)
            var page: String? = null
            do {
                val answer = client.readRecords(ReadRecordsRequest(BloodPressureRecord::class, filter, pageToken = page))
                answer.records.mapTo(records) { r ->
                    CoreBloodPressure.Record(r.metadata.id, r.time.epochSecond, HealthConnectImporter.localDayKey(r.time, r.zoneOffset, zone),
                        r.systolic.inMillimetersOfMercury, r.diastolic.inMillimetersOfMercury)
                }
                page = answer.pageToken
            } while (page != null)
            start?.toString() ?: "0000-01-01"
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("BloodPressure", "Health Connect read failed: ${e.javaClass.simpleName}")
            return Outcome.Failed
        }
        val changed = CoreBloodPressure.replace(records, from, "9999-12-31") ?: return Outcome.Failed
        return Outcome.Read(records.size, changed)
    }
}
