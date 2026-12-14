package com.gulfphysio.jobs.di

import android.content.Context
import androidx.room.Room
import com.gulfphysio.jobs.BuildConfig
import com.gulfphysio.jobs.data.local.AppDatabase
import com.gulfphysio.jobs.data.local.FxRateDao
import com.gulfphysio.jobs.data.local.ReportDao
import com.gulfphysio.jobs.data.remote.BackendInterceptor
import com.gulfphysio.jobs.data.remote.GulfPhysioApi
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.logging.HttpLoggingInterceptor
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory
import java.util.concurrent.TimeUnit
import javax.inject.Singleton

@Module
@InstallIn(SingletonComponent::class)
object AppModule {

    @Provides
    @Singleton
    fun provideJson(): Json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
        coerceInputValues = true
        isLenient = true
    }

    @Provides
    @Singleton
    fun provideOkHttp(backendInterceptor: BackendInterceptor): OkHttpClient =
        OkHttpClient.Builder()
            .addInterceptor(backendInterceptor)
            .apply {
                if (BuildConfig.DEBUG) {
                    addInterceptor(HttpLoggingInterceptor().apply { level = HttpLoggingInterceptor.Level.BASIC })
                }
            }
            .connectTimeout(20, TimeUnit.SECONDS)
            // A manual "trigger now" crawls every portal before answering.
            .readTimeout(5, TimeUnit.MINUTES)
            .writeTimeout(30, TimeUnit.SECONDS)
            .retryOnConnectionFailure(true)
            .build()

    @Provides
    @Singleton
    fun provideApi(client: OkHttpClient, json: Json): GulfPhysioApi =
        Retrofit.Builder()
            .baseUrl(BackendInterceptor.PLACEHOLDER_BASE_URL)
            .client(client)
            .addConverterFactory(json.asConverterFactory("application/json".toMediaType()))
            .build()
            .create(GulfPhysioApi::class.java)

    @Provides
    @Singleton
    fun provideDatabase(@ApplicationContext context: Context): AppDatabase =
        Room.databaseBuilder(context, AppDatabase::class.java, AppDatabase.NAME)
            .fallbackToDestructiveMigration()
            .build()

    @Provides
    fun provideReportDao(db: AppDatabase): ReportDao = db.reportDao()

    @Provides
    fun provideFxRateDao(db: AppDatabase): FxRateDao = db.fxRateDao()
}
