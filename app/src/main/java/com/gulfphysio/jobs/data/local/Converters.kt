package com.gulfphysio.jobs.data.local

import androidx.room.TypeConverter
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json

class Converters {
    private val json = Json { ignoreUnknownKeys = true }
    private val listSer = ListSerializer(String.serializer())
    private val mapSer = MapSerializer(String.serializer(), Double.serializer())

    @TypeConverter
    fun fromList(value: List<String>): String = json.encodeToString(listSer, value)

    @TypeConverter
    fun toList(value: String): List<String> =
        runCatching { json.decodeFromString(listSer, value) }.getOrDefault(emptyList())

    @TypeConverter
    fun fromMap(value: Map<String, Double>): String = json.encodeToString(mapSer, value)

    @TypeConverter
    fun toMap(value: String): Map<String, Double> =
        runCatching { json.decodeFromString(mapSer, value) }.getOrDefault(emptyMap())
}
