package dev.ondori.digues.domain

internal object CodeHighlighter {
    enum class Kind { Keyword, Type, Function, Literal, Number, Comment, Constant, Insert, Delete }
    data class Token(val start: Int, val end: Int, val kind: Kind)

    private val keywords = ("as async await break case catch class const continue data def default defer do else enum export " +
        "extension false finally for from fun func function guard if import in interface internal is lambda let mut new " +
        "null object of open override package private protected public raise return self static struct suspend switch " +
        "this throw throws trait true try type typeof val var void when where while yield select update insert into " +
        "delete and or not use fn impl pub match print!").split(' ').toSet()
    private val constants = setOf("nil", "true", "false", "null", "None", "True", "False", "undefined", "NaN")

    fun tokens(source: String, language: String?): List<Token> {
        val tokens = mutableListOf<Token>()
        if (language?.lowercase() in listOf("patch", "diff") || source.startsWith("diff --git ")) {
            var start = 0
            for (line in source.split('\n')) {
                val kind = when {
                    line.startsWith("--- ") || line.startsWith("+++ ") || line.startsWith("diff ") ||
                        line.startsWith("index ") -> Kind.Comment
                    line.startsWith("@@") -> Kind.Function
                    line.startsWith('+') -> Kind.Insert
                    line.startsWith('-') -> Kind.Delete
                    else -> null
                }
                if (kind != null) tokens += Token(start, start + line.length, kind)
                start += line.length + 1
            }
            return tokens
        }
        var i = 0
        while (i < source.length) {
            val start = i
            val ch = source[i++]
            val kind = when {
                ch == '#' || ch == '/' && source.getOrNull(i) == '/' -> {
                    i = source.indexOf('\n', i).takeIf { it >= 0 } ?: source.length
                    Kind.Comment
                }
                ch == '/' && source.getOrNull(i) == '*' -> {
                    i = source.indexOf("*/", i + 1).takeIf { it >= 0 }?.plus(2) ?: source.length
                    Kind.Comment
                }
                ch == '"' || ch == '\'' || ch == '`' -> {
                    while (i < source.length) {
                        val current = source[i++]
                        if (current == ch) break
                        if (current == '\\' && i < source.length) i++
                    }
                    Kind.Literal
                }
                ch.isDigit() -> {
                    while (i < source.length && (source[i].isLetterOrDigit() || source[i] == '_' || source[i] == '.')) i++
                    Kind.Number
                }
                ch.isLetter() || ch == '_' -> {
                    while (i < source.length && (source[i].isLetterOrDigit() || source[i] == '_')) i++
                    val word = source.substring(start, i)
                    when {
                        word in constants -> Kind.Constant
                        word.lowercase() in keywords -> Kind.Keyword
                        source.getOrNull(i) == '(' -> Kind.Function
                        ch.isUpperCase() -> Kind.Type
                        else -> null
                    }
                }
                else -> null
            }
            if (kind != null) tokens += Token(start, i, kind)
        }
        return tokens
    }
}
