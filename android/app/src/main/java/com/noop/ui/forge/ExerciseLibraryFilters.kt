package com.noop.ui.forge

import com.noop.core.CoreTrainingLibrary
import java.text.Normalizer
import java.util.Locale

/** Presentation-only text and facet filtering over the core's reviewed library metadata. */
internal data class ExerciseLibraryFilters(val query: String = "", val region: String? = null,
                                          val muscle: String? = null, val equipment: String? = null,
                                          val mode: String? = null, val favoritesOnly: Boolean = false) {
    fun apply(rows: List<CoreTrainingLibrary.Row>, favorites: Set<String>,
              muscles: Map<String, String>, equipmentNames: Map<String, String>, availableIds: Set<String> = emptySet(),
              /** What the core's search finds for [query], best first (abbreviations, any order, a slip of the finger). */
              found: List<String> = emptyList()): List<CoreTrainingLibrary.Row> {
        val needle = searchable(query.trim())
        val listed = rows.filter { e ->
            (region == null || region == e.region) &&
                (muscle == null || muscle in e.matchingMuscles) &&
                (equipment == null || (equipment == "available" && e.id in availableIds) || equipment in e.equipment) &&
                (mode == null || mode == e.mode) && (!favoritesOnly || e.id in favorites)
        }
        if (needle.isEmpty()) return listed
        // Best hits first, then what only matches by its muscle or equipment; a near miss gives way when something
        // matches as typed (iOS `filteredExercises`).
        val typed = listed.filter { e ->
            (listOf(e.title, e.englishTitle) + e.aliases + e.matchingMuscles + e.equipment +
                e.matchingMuscles.mapNotNull(muscles::get) + e.equipment.mapNotNull(equipmentNames::get))
                .any { searchable(it).contains(needle) }
        }
        val byId = listed.associateBy { it.id }
        val ranked = found.mapNotNull(byId::get)
        val rankedIds = ranked.map { it.id }.toSet()
        val rest = typed.filter { it.id !in rankedIds }
        return if (typed.isNotEmpty() && typed.none { it.id in rankedIds }) rest + ranked else ranked + rest
    }
    companion object {
        private fun searchable(value: String): String = Normalizer.normalize(value, Normalizer.Form.NFD)
            .replace(Regex("\\p{M}+"), "").lowercase(Locale.ROOT)
    }
}
