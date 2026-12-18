package io.wowgallery.wowgallery

import com.twitter.twittertext.TwitterTextParser

/** A bounded pure function; no network, credentials or script execution. */
object SourceTextValidation {
    fun validate(text: String): Map<String, Any?> {
        require(text.length <= 10000) { "Text exceeds validation resource limit" }
        val parsed = TwitterTextParser.parseTweet(text.trim())
        return mapOf("valid" to parsed.isValid, "length" to parsed.weightedLength, "limit" to 280,
            "code" to if (parsed.isValid) null else if (text.isBlank()) "reply_empty" else "reply_invalid",
            "message" to if (parsed.isValid) null else if (text.isBlank()) HostNativeStrings.text("请输入回复内容", "Enter a reply")
                else HostNativeStrings.text("回复超过 X 字数限制或包含无效字符（链接按 23 计）", "Reply exceeds the X character limit or contains invalid characters (links count as 23)"))
    }
}
