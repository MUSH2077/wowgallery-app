/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.scene
internal object ShaderGlesFixer {
    private data class Token(val text: String, val start: Int, val end: Int)
    private val integerTypes = setOf("int", "uint", "ivec2", "ivec3", "ivec4", "uvec2", "uvec3", "uvec4")
    private val compoundAssignmentParts = setOf("+", "-", "*", "/", "%", "&", "|", "^", "<<", ">>")

    fun fix(source: String): String {
        val tokens = tokenize(source)
        if (tokens.isEmpty()) return source
        val protected = BooleanArray(source.length)
        val integerNames = integerNames(tokens)
        protectPreprocessorLines(source, protected)
        protectGroups(tokens, protected, "[", "]")
        protectGroups(tokens, protected, "layout", ")")
        protectForLoops(tokens, protected)
        protectIntegerDeclarations(tokens, protected)
        protectIntegerAssignments(tokens, protected, integerNames)
        protectIntegerConstructors(tokens, protected)
        protectIntegerFunctionArguments(tokens, protected, integerFunctionArguments(tokens))
        protectCaseLabels(tokens, protected)
        protectIntegerFunctionReturns(tokens, protected, integerNames)
        protectIntegerComparisons(tokens, protected, integerNames)

        val replacements = tokens.asSequence()
            .filter { token ->
                token.text.matches(Regex("[0-9]+")) &&
                    !protected[token.start] &&
                    !protected[token.end - 1]
            }
            .toList()
        if (replacements.isEmpty()) return source
        val result = StringBuilder(source)
        replacements.asReversed().forEach { token ->
            result.insert(token.end, ".0")
        }
        return result.toString()
    }

    private fun tokenize(source: String): List<Token> {
        val tokens = mutableListOf<Token>()
        var index = 0
        while (index < source.length) {
            val char = source[index]
            when {
                char.isWhitespace() -> index++
                char == '/' && source.getOrNull(index + 1) == '/' ->
                    index = source.indexOf('\n', index).let { if (it < 0) source.length else it + 1 }
                char == '/' && source.getOrNull(index + 1) == '*' -> {
                    val end = source.indexOf("*/", index + 2)
                    index = if (end < 0) source.length else end + 2
                }
                char == '#' && source.substring(source.lastIndexOf('\n', index - 1) + 1, index)
                    .isBlank() -> {
                    index = nextDirectiveEnd(source, index)
                }
                char.isLetter() || char == '_' -> {
                    val start = index++
                    while (source.getOrNull(index)?.let { it.isLetterOrDigit() || it == '_' } == true) index++
                    tokens.add(Token(source.substring(start, index), start, index))
                }
                char.isDigit() || char == '.' && source.getOrNull(index + 1)?.isDigit() == true -> {
                    val start = index
                    if (char == '.') {
                        index++
                        while (source.getOrNull(index)?.isDigit() == true) index++
                    } else {
                        while (source.getOrNull(index)?.isDigit() == true) index++
                        if (source.getOrNull(start) == '0' && source.getOrNull(index) in listOf('x', 'X')) {
                            index++
                            while (source.getOrNull(index)?.let { it.isDigit() || it.lowercaseChar() in 'a'..'f' } == true) index++
                        } else if (source.getOrNull(index) == '.') {
                            index++
                            while (source.getOrNull(index)?.isDigit() == true) index++
                        }
                    }
                    if (source.getOrNull(index) in listOf('e', 'E')) {
                        val exponent = index++
                        if (source.getOrNull(index) in listOf('+', '-')) index++
                        val digits = index
                        while (source.getOrNull(index)?.isDigit() == true) index++
                        if (digits == index) index = exponent
                    }
                    while (source.getOrNull(index) in listOf('f', 'F', 'u', 'U', 'l', 'L')) index++
                    tokens.add(Token(source.substring(start, index), start, index))
                }
                else -> {
                    val start = index
                    val two = source.substring(index, (index + 2).coerceAtMost(source.length))
                    index += if (two in setOf("++", "--", "<<", ">>", "&&", "||", "==", "!=", "<=", ">=")) 2 else 1
                    tokens.add(Token(source.substring(start, index), start, index))
                }
            }
        }
        return tokens
    }

    private fun nextDirectiveEnd(source: String, start: Int): Int {
        var end = start
        while (end < source.length) {
            val newline = source.indexOf('\n', end)
            if (newline < 0) return source.length
            var backslashes = 0
            var cursor = newline - 1
            while (cursor >= start && source[cursor] == '\\') {
                backslashes++
                cursor--
            }
            end = newline + 1
            if (backslashes % 2 == 0) return end
        }
        return source.length
    }

    private fun protectPreprocessorLines(source: String, protected: BooleanArray) {
        var lineStart = 0
        while (lineStart < source.length) {
            val end = nextDirectiveEnd(source, lineStart)
            val first = source.indexOfFirstNonWhitespace(lineStart, end)
            if (first >= 0 && source[first] == '#') {
                for (index in first until end) protected[index] = true
            }
            lineStart = source.indexOf('\n', lineStart).let { if (it < 0) source.length else it + 1 }
        }
    }

    private fun String.indexOfFirstNonWhitespace(start: Int, end: Int): Int {
        for (index in start until end) if (!this[index].isWhitespace()) return index
        return -1
    }

    private fun protectGroups(tokens: List<Token>, protected: BooleanArray, open: String, close: String) {
        for (index in tokens.indices) {
            val start = if (open == "layout" && tokens[index].text == open &&
                tokens.getOrNull(index + 1)?.text == "(") index + 1
            else if (tokens[index].text == open) index else continue
            var depth = 0
            for (cursor in start until tokens.size) {
                when (tokens[cursor].text) {
                    open.takeIf { it != "layout" } ?: "(" -> depth++
                    close -> depth--
                }
                if (depth == 0) {
                    mark(protected, tokens[index].start, tokens[cursor].end)
                    break
                }
            }
        }
    }

    private fun protectForLoops(tokens: List<Token>, protected: BooleanArray) {
        for (index in tokens.indices) {
            if (tokens[index].text != "for" || tokens.getOrNull(index + 1)?.text != "(") continue
            var depth = 0
            for (cursor in index + 1 until tokens.size) {
                when (tokens[cursor].text) {
                    "(" -> depth++
                    ")" -> depth--
                }
                if (depth == 0) {
                    mark(protected, tokens[index].start, tokens[cursor].end)
                    break
                }
            }
        }
    }

    private fun protectIntegerDeclarations(tokens: List<Token>, protected: BooleanArray) {
        for (index in tokens.indices) {
            if (tokens[index].text !in setOf("int", "uint")) continue
            val name = tokens.getOrNull(index + 1) ?: continue
            if (!name.text.matches(Regex("[A-Za-z_]\\w*"))) continue
            var end = index + 2
            while (end < tokens.size && tokens[end].text != ";" && tokens[end].text != "{") end++
            if (end < tokens.size && tokens[end].text == ";") {
                mark(protected, tokens[index].start, tokens[end].end)
            }
        }
    }

    private fun protectIntegerConstructors(tokens: List<Token>, protected: BooleanArray) {
        val integerType = Regex("(?:[iu]vec[234]|u?int)")
        for (index in 0 until tokens.lastIndex) {
            if (integerType.matches(tokens[index].text) && tokens[index + 1].text == "(") {
                var depth = 0
                for (cursor in index + 1 until tokens.size) {
                    if (tokens[cursor].text == "(") depth++
                    if (tokens[cursor].text == ")") depth--
                    if (depth == 0) {
                        mark(protected, tokens[index].start, tokens[cursor].end)
                        break
                    }
                }
            }
        }
    }

    private fun integerFunctionArguments(tokens: List<Token>): Map<String, Set<Int>> {
        val arguments = mutableMapOf<String, MutableSet<Int>>()
        val returnType = Regex("(?:void|bool|int|uint|float|double|[biud]?vec[234]|mat[234](?:x[234])?)")
        for (index in 1 until tokens.lastIndex) {
            if (!returnType.matches(tokens[index - 1].text) ||
                !tokens[index].text.matches(Regex("[A-Za-z_]\\w*")) ||
                tokens[index + 1].text != "(") continue
            var depth = 0
            var argumentIndex = 0
            var isIntegerArgument = false
            for (cursor in index + 2 until tokens.size) {
                when (tokens[cursor].text) {
                    "(" -> depth++
                    ")" -> {
                        if (depth == 0) {
                            if (isIntegerArgument) {
                                arguments.getOrPut(tokens[index].text) { mutableSetOf() }
                                    .add(argumentIndex)
                            }
                            break
                        }
                        depth--
                    }
                    "," -> if (depth == 0) {
                        if (isIntegerArgument) {
                            arguments.getOrPut(tokens[index].text) { mutableSetOf() }
                                .add(argumentIndex)
                        }
                        argumentIndex++
                        isIntegerArgument = false
                    }
                    "int", "uint" -> if (depth == 0) isIntegerArgument = true
                }
            }
        }
        return arguments
    }

    private fun protectIntegerFunctionArguments(
        tokens: List<Token>,
        protected: BooleanArray,
        signatures: Map<String, Set<Int>>,
    ) {
        val integerArguments = mutableMapOf(
            "texelFetch" to setOf(2),
            "texelFetchOffset" to setOf(2),
            "textureSize" to setOf(1),
            "textureGather" to setOf(2),
            "textureGatherOffset" to setOf(2),
            "textureGatherOffsets" to setOf(2),
            "bitfieldExtract" to setOf(1, 2),
            "bitfieldInsert" to setOf(2, 3),
        )
        signatures.forEach { (name, positions) ->
            integerArguments[name] = integerArguments[name].orEmpty() + positions
        }
        for (index in 0 until tokens.lastIndex) {
            val positions = integerArguments[tokens[index].text] ?: continue
            if (tokens[index + 1].text != "(") continue
            var depth = 0
            var argumentIndex = 0
            var argumentStart = index + 2
            for (cursor in index + 1 until tokens.size) {
                when (tokens[cursor].text) {
                    "(" -> depth++
                    ")" -> {
                        depth--
                        if (depth == 0) {
                            if (argumentIndex in positions && argumentStart < cursor) {
                                mark(protected, tokens[argumentStart].start, tokens[cursor].start)
                            }
                            break
                        }
                    }
                    "," -> if (depth == 1) {
                        if (argumentIndex in positions && argumentStart < cursor) {
                            mark(protected, tokens[argumentStart].start, tokens[cursor].start)
                        }
                        argumentIndex++
                        argumentStart = cursor + 1
                    }
                }
            }
        }
    }

    private fun protectCaseLabels(tokens: List<Token>, protected: BooleanArray) {
        for (index in tokens.indices) {
            if (tokens[index].text != "case") continue
            var cursor = index + 1
            while (cursor < tokens.size && tokens[cursor].text != ":") cursor++
            if (cursor < tokens.size) mark(protected, tokens[index].start, tokens[cursor].end)
        }
    }

    private fun integerNames(tokens: List<Token>): Set<String> = buildSet {
        for (index in 0 until tokens.lastIndex) {
            if (tokens[index].text !in setOf("int", "uint")) continue
            val name = tokens[index + 1].text
            if (name.matches(Regex("[A-Za-z_]\\w*"))) add(name)
        }
    }

    private fun protectIntegerAssignments(
        tokens: List<Token>,
        protected: BooleanArray,
        integerNames: Set<String>,
    ) {
        for (index in tokens.indices) {
            if (tokens[index].text != "=") continue
            var target = index - 1
            if (target >= 0 && tokens[target].text in compoundAssignmentParts) target--
            if (target >= 0 && tokens[target].text == "]") {
                var brackets = 0
                while (target >= 0) {
                    when (tokens[target].text) {
                        "]" -> brackets++
                        "[" -> if (--brackets == 0) {
                            target--
                            break
                        }
                    }
                    target--
                }
            }
            if (!isIntegerIdentifier(tokens, target, integerNames)) continue

            var end = index + 1
            var depth = 0
            while (end < tokens.size) {
                when (tokens[end].text) {
                    "(", "[" -> depth++
                    ")", "]" -> if (depth > 0) depth--
                    ";", "}" -> if (depth == 0) break
                }
                end++
            }
            protectIntegerLiterals(tokens, index + 1, end, protected)
        }
    }

    private fun isIntegerIdentifier(
        tokens: List<Token>,
        index: Int,
        integerNames: Set<String>,
    ): Boolean = tokens.getOrNull(index)?.text in integerNames &&
        tokens.getOrNull(index - 1)?.text != "."

    private fun isIntegerEvidence(
        tokens: List<Token>,
        index: Int,
        integerNames: Set<String>,
    ): Boolean {
        if (isIntegerIdentifier(tokens, index, integerNames)) return true
        return tokens.getOrNull(index)?.text in integerTypes &&
            tokens.getOrNull(index + 1)?.text == "(" &&
            tokens.getOrNull(index - 1)?.text != "."
    }

    private fun protectIntegerComparisons(
        tokens: List<Token>,
        protected: BooleanArray,
        integerNames: Set<String>,
    ) {
        val operators = setOf("==", "!=", "<", ">", "<=", ">=")
        for (index in tokens.indices) {
            if (tokens[index].text !in operators) continue
            val leftStart = comparisonOperandStart(tokens, index)
            val rightEnd = comparisonOperandEnd(tokens, index)
            val hasIntegerEvidence = (leftStart until index).any {
                isIntegerEvidence(tokens, it, integerNames)
            } || (index + 1 until rightEnd).any {
                isIntegerEvidence(tokens, it, integerNames)
            }
            if (!hasIntegerEvidence) continue
            protectIntegerLiterals(tokens, leftStart, index, protected)
            protectIntegerLiterals(tokens, index + 1, rightEnd, protected)
        }
    }

    private fun protectIntegerFunctionReturns(
        tokens: List<Token>,
        protected: BooleanArray,
        integerNames: Set<String>,
    ) {
        for (index in 1 until tokens.lastIndex) {
            if (tokens[index - 1].text !in setOf("int", "uint") ||
                !tokens[index].text.matches(Regex("[A-Za-z_]\\w*")) ||
                tokens[index + 1].text != "(") continue
            var depth = 0
            var signatureEnd = -1
            for (cursor in index + 1 until tokens.size) {
                when (tokens[cursor].text) {
                    "(" -> depth++
                    ")" -> if (--depth == 0) {
                        signatureEnd = cursor
                        break
                    }
                }
            }
            val bodyStart = signatureEnd + 1
            if (signatureEnd < 0 || tokens.getOrNull(bodyStart)?.text != "{") continue
            depth = 0
            var bodyEnd = -1
            for (cursor in bodyStart until tokens.size) {
                when (tokens[cursor].text) {
                    "{" -> depth++
                    "}" -> if (--depth == 0) {
                        bodyEnd = cursor
                        break
                    }
                }
            }
            if (bodyEnd < 0) continue
            var cursor = bodyStart + 1
            while (cursor < bodyEnd) {
                if (tokens[cursor].text != "return") {
                    cursor++
                    continue
                }
                var end = cursor + 1
                var nested = 0
                while (end < bodyEnd) {
                    when (tokens[end].text) {
                        "(", "[" -> nested++
                        ")", "]" -> nested--
                        ";" -> if (nested == 0) break
                    }
                    end++
                }
                val expression = tokens.subList(cursor + 1, end)
                val hasIntegerEvidence = (cursor + 1 until end).any {
                    isIntegerEvidence(tokens, it, integerNames)
                }
                val isIntegerExpression = expression.all {
                    it.text.matches(Regex("[0-9]+[uU]?")) ||
                        it.text in setOf("+", "-", "*", "/", "%", "<<", ">>", "&", "|", "^", "~", "(", ")")
                }
                if (hasIntegerEvidence || isIntegerExpression) {
                    protectIntegerLiterals(tokens, cursor + 1, end, protected)
                }
                cursor = end + 1
            }
        }
    }

    private fun comparisonOperandStart(tokens: List<Token>, operator: Int): Int {
        var depth = 0
        for (index in operator - 1 downTo 0) {
            when (tokens[index].text) {
                ")" -> depth++
                "(" -> if (depth == 0) return index + 1 else depth--
                "]" -> depth++
                "[" -> if (depth > 0) depth--
                ";", "{", "}", ",", "?", ":", "&&", "||",
                "=", "==", "!=", "<", ">", "<=", ">=" ->
                    if (depth == 0) return index + 1
            }
        }
        return 0
    }

    private fun comparisonOperandEnd(tokens: List<Token>, operator: Int): Int {
        var depth = 0
        for (index in operator + 1 until tokens.size) {
            when (tokens[index].text) {
                "(" -> depth++
                ")" -> if (depth == 0) return index else depth--
                "[" -> depth++
                "]" -> if (depth > 0) depth--
                ";", "{", "}", ",", "?", ":", "&&", "||",
                "=", "==", "!=", "<", ">", "<=", ">=" ->
                    if (depth == 0) return index
            }
        }
        return tokens.size
    }

    private fun protectIntegerLiterals(
        tokens: List<Token>,
        start: Int,
        end: Int,
        protected: BooleanArray,
    ) {
        for (index in start until end) {
            if (tokens[index].text.matches(Regex("[0-9]+"))) {
                mark(protected, tokens[index].start, tokens[index].end)
            }
        }
    }

    private fun mark(protected: BooleanArray, start: Int, end: Int) {
        for (index in start until end) protected[index] = true
    }
}
