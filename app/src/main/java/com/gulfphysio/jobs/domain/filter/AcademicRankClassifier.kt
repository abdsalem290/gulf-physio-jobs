package com.gulfphysio.jobs.domain.filter

import com.gulfphysio.jobs.domain.model.AcademicRank

/**
 * Bilingual rank classifier (mirrors backend/app/ranks.py). Used on the device as a second gate so
 * that nothing below Assistant Professor ever reaches the screen, even if the server is misconfigured.
 */
object AcademicRankClassifier {

    private val excluded = listOf(
        Regex("""post[\s-]?doc""", RegexOption.IGNORE_CASE),
        Regex("""postdoctoral""", RegexOption.IGNORE_CASE),
        Regex("""\b(lab(oratory)?|research)\s+(technician|assistant|associate|scientist)\b""", RegexOption.IGNORE_CASE),
        Regex("""\bteaching\s+assistant\b""", RegexOption.IGNORE_CASE),
        Regex("""\btechnician\b""", RegexOption.IGNORE_CASE),
        Regex("""ما\s*بعد\s*الدكتوراه"""),
        Regex("""فني\s*مختبر"""),
        Regex("""معيد"""),
    )

    private val assistant = listOf(
        Regex("""(?<!teaching\s)(?<!research\s)(?<!lab\s)\bassist(ant|\.)(?=[\s/,&a-z.]{0,30}prof)""", RegexOption.IGNORE_CASE),
        Regex("""أستاذ\s*مساعد|استاذ\s*مساعد"""),
    )
    private val associate = listOf(
        Regex("""(?<!research\s)\bassoc(iate|\.)(?=[\s/,&a-z.]{0,30}prof)""", RegexOption.IGNORE_CASE),
        Regex("""أستاذ\s*مشارك|استاذ\s*مشارك"""),
    )
    private val full = listOf(
        Regex("""\bfull\b(?=[\s/,&a-z.]{0,20}prof)""", RegexOption.IGNORE_CASE),
        Regex("""\bprofessor\b""", RegexOption.IGNORE_CASE),
        Regex("""بروفيسور|بروفسور"""),
        Regex("""(?:^|[\s/،,(])(?:أستاذ|استاذ)(?!\s*(?:مساعد|مشارك))(?:\s*دكتور)?(?:$|[\s/،,)])"""),
    )

    /** Ranks explicitly named in a title. "Open rank" titles return all three. */
    fun classify(text: String): Set<AcademicRank> {
        val t = text.replace('\u00A0', ' ')
        val ranks = mutableSetOf<AcademicRank>()
        if (assistant.any { it.containsMatchIn(t) }) ranks += AcademicRank.ASSISTANT
        if (associate.any { it.containsMatchIn(t) }) ranks += AcademicRank.ASSOCIATE
        val stripped = t
            .replace(Regex("""(assist(ant|\.)|assoc(iate|\.)|full)[\s/,&a-z.]{0,30}?prof\w*""", RegexOption.IGNORE_CASE), " ")
            .replace(Regex("""(أستاذ|استاذ)\s*(مساعد|مشارك)"""), " ")
        if (full.first().containsMatchIn(t) || full.drop(1).any { it.containsMatchIn(stripped) }) ranks += AcademicRank.FULL
        if (Regex("""open[\s-]+rank|all\s+ranks|جميع\s+الرتب""", RegexOption.IGNORE_CASE).containsMatchIn(t)) {
            ranks += AcademicRank.entries
        }
        if (ranks.isEmpty() && excluded.any { it.containsMatchIn(t) }) return emptySet()
        return ranks
    }

    fun isEligible(text: String): Boolean = classify(text).isNotEmpty()
}
