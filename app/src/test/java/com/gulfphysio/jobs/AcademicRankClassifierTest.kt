package com.gulfphysio.jobs

import com.gulfphysio.jobs.domain.filter.AcademicRankClassifier
import com.gulfphysio.jobs.domain.model.AcademicRank
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AcademicRankClassifierTest {
    @Test fun english() {
        assertEquals(setOf(AcademicRank.ASSISTANT), AcademicRankClassifier.classify("Assistant Professor of Physiology"))
        assertEquals(setOf(AcademicRank.ASSOCIATE), AcademicRankClassifier.classify("Associate Professor - Medical Physiology"))
        assertEquals(setOf(AcademicRank.FULL), AcademicRankClassifier.classify("Professor, Department of Physiology"))
        assertEquals(
            setOf(AcademicRank.ASSISTANT, AcademicRank.ASSOCIATE),
            AcademicRankClassifier.classify("Assistant/Associate Professor in Human Physiology"),
        )
        assertEquals(AcademicRank.entries.toSet(), AcademicRankClassifier.classify("Faculty, Physiology (Open Rank)"))
    }

    @Test fun arabic() {
        assertEquals(setOf(AcademicRank.ASSISTANT), AcademicRankClassifier.classify("أستاذ مساعد - علم وظائف الأعضاء"))
        assertEquals(setOf(AcademicRank.ASSOCIATE), AcademicRankClassifier.classify("أستاذ مشارك في الفسيولوجيا"))
        assertEquals(setOf(AcademicRank.FULL), AcademicRankClassifier.classify("أستاذ في قسم الفسيولوجيا"))
    }

    @Test fun excluded() {
        assertTrue(AcademicRankClassifier.classify("Postdoctoral Fellow, Physiology").isEmpty())
        assertTrue(AcademicRankClassifier.classify("Lab Technician - Physiology").isEmpty())
        assertTrue(AcademicRankClassifier.classify("Lecturer in Physiology").isEmpty())
        assertTrue(AcademicRankClassifier.classify("فني مختبر فسيولوجيا").isEmpty())
    }
}
