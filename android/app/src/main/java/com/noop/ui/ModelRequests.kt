package com.noop.ui

import com.noop.core.CoreCoach.ModelAction
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/** Main-thread coordination only. Picker edits can run while the provider is responding. */
internal class ModelRequests(private val scope: CoroutineScope) {
    private val fetch = MutableStateFlow<Job?>(null)
    private var reset: Job? = null
    val refreshing = fetch.map { it != null }

    fun invalidate() {
        fetch.value?.cancel()
        fetch.value = null
    }

    fun launch(action: ModelAction, enabled: Boolean = false, run: suspend () -> Unit) {
        if (action == ModelAction.CHECK && fetch.value != null) return
        val fetching = when (action) {
            ModelAction.CHECK, ModelAction.REFRESH, ModelAction.SIGNED_IN -> true
            ModelAction.DAILY -> enabled && fetch.value == null
            else -> false
        }
        if (action == ModelAction.RESET || fetching) invalidate()
        val priorReset = reset
        val job = scope.launch(start = CoroutineStart.LAZY) {
            priorReset?.join()
            run()
        }
        if (action == ModelAction.RESET) reset = job
        if (fetching) {
            fetch.value = job
            job.invokeOnCompletion { fetch.compareAndSet(job, null) }
        }
        job.start()
    }
}
