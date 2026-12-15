package com.gulfphysio.jobs.data.local

import androidx.room.Database
import androidx.room.RoomDatabase
import androidx.room.TypeConverters

@Database(
    entities = [DailyReportEntity::class, JobEntity::class, FxRateEntity::class],
    version = 2, // 2: Bahrain count (destructive migration: cached reports are downloaded again)
    exportSchema = false,
)
@TypeConverters(Converters::class)
abstract class AppDatabase : RoomDatabase() {
    abstract fun reportDao(): ReportDao
    abstract fun fxRateDao(): FxRateDao

    companion object {
        const val NAME = "gulf_physio.db"
    }
}
