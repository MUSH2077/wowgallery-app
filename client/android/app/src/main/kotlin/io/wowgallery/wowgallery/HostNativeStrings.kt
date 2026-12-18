package io.wowgallery.wowgallery

import java.util.Locale
import java.text.NumberFormat

/** App-owned strings follow the UI preference; OS dialogs follow Android. */
object HostNativeStrings {
    @Volatile var uiLocale: String? = null
    private val chinese: Boolean get() = uiLocale?.startsWith("zh") ?: (Locale.getDefault().language == "zh")
    fun text(zh: String, en: String): String = if (chinese) zh else en
    fun number(value: Int): String = NumberFormat.getIntegerInstance(if (chinese) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH).format(value)
}
