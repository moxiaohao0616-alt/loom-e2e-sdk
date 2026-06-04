package com.foru56.e2e.sdk.internal

import org.json.JSONObject
import java.io.BufferedReader
import java.net.HttpURLConnection
import java.net.URL

/**
 * 极简 HTTP,用于描述符拉取与就绪回传。刻意用 java.net.HttpURLConnection,不引入第三方
 * 网络库,避免与宿主网络栈版本冲突。调用方负责放到 IO 线程(SDK 用 Dispatchers.IO)。
 */
internal object HttpClient {

    data class Response(val code: Int, val body: String)

    fun get(url: String, bearer: String?, headers: Map<String, String> = emptyMap()): Response {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 15_000
            readTimeout = 15_000
            if (!bearer.isNullOrEmpty()) setRequestProperty("Authorization", "Bearer $bearer")
            setRequestProperty("Accept", "application/json")
            for ((k, v) in headers) if (v.isNotEmpty()) setRequestProperty(k, v)
        }
        return conn.use()
    }

    fun postJson(url: String, bearer: String?, payload: JSONObject): Response {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 15_000
            readTimeout = 15_000
            doOutput = true
            if (!bearer.isNullOrEmpty()) setRequestProperty("Authorization", "Bearer $bearer")
            setRequestProperty("Content-Type", "application/json")
        }
        conn.outputStream.use { it.write(payload.toString().toByteArray(Charsets.UTF_8)) }
        return conn.use()
    }

    private fun HttpURLConnection.use(): Response {
        return try {
            val code = responseCode
            val stream = if (code in 200..299) inputStream else errorStream
            val body = stream?.bufferedReader()?.use(BufferedReader::readText) ?: ""
            Response(code, body)
        } finally {
            disconnect()
        }
    }
}
