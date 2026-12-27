package com.noop.protocol

/** Earlier 4.0 stores can also contain @72 counts. Reject them before chart bucketing and unit conversion. */
internal fun timelineSkinTemperature(raw: Int, family: DeviceFamily): Double? {
    if (family == DeviceFamily.WHOOP4 && raw !in Whoop4SkinTemp.WORN_MIN_RAW..Whoop4SkinTemp.WORN_MAX_RAW) {
        return null
    }
    return skinTempCelsius(raw, family)
}
