package com.noop.notif

internal enum class BuzzType { Once, UntilTapped, UntilDismissed }

internal data class BuzzPattern(
    val type: BuzzType = BuzzType.Once,
    val loops: Int = 1,
    val delaySeconds: Int = 4,
    val timeoutSeconds: Int = 30,
    val dismiss: Boolean = false,
) {
    init {
        require(loops in 1..MAX_PULSES && delaySeconds > 0 && timeoutSeconds > 0)
    }

    val encoded get() = "v2:$type:$loops:$delaySeconds:$timeoutSeconds:$dismiss"

    companion object {
        const val MAX_PULSES = 8
        val Single = BuzzPattern()
        val Double = BuzzPattern(loops = 2)
        val Triple = BuzzPattern(loops = 3)
        val UntilTapped = BuzzPattern(BuzzType.UntilTapped)
        val UntilDismissed = BuzzPattern(BuzzType.UntilDismissed, 3)

        fun parseCount(input: String): Int? = input.toIntOrNull()?.takeIf { it in 1..MAX_PULSES }

        fun fromStored(name: String?): BuzzPattern = when (name) {
            null, "Single" -> Single
            "Double" -> Double
            "Triple" -> Triple
            "Long" -> BuzzPattern(loops = 5)
            "UntilTapped" -> UntilTapped
            "UntilDismissed" -> UntilDismissed
            else -> when {
                name.startsWith("Custom:") -> name.substringAfter(':').toIntOrNull()?.takeIf { it > 0 }
                    ?.let { BuzzPattern(loops = it.coerceAtMost(MAX_PULSES)) } ?: Double
                name.startsWith("v2:") -> runCatching {
                    val parts = name.split(':')
                    BuzzPattern(BuzzType.valueOf(parts[1]), parts[2].toInt(), parts[3].toInt(),
                        parts[4].toInt(), parts[5].toBooleanStrictOrNull() ?: false)
                }.getOrDefault(Single)
                else -> Double
            }
        }
    }
}
