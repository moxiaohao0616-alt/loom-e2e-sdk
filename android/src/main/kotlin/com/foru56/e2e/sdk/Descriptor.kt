package com.foru56.e2e.sdk

import org.json.JSONObject

/** 环境描述符 JSON ↔ EnvironmentDescriptor 的解析。容错:缺字段给默认值,坏结构抛 IllegalArgumentException。 */
internal object DescriptorCodec {

    fun parse(json: String): EnvironmentDescriptor {
        val root = JSONObject(json)
        val envObj = root.optJSONObject("environment")
            ?: throw IllegalArgumentException("descriptor 缺少 environment")

        val baseUrls = LinkedHashMap<String, String>()
        envObj.optJSONObject("baseUrls")?.let { obj ->
            for (key in obj.keys()) baseUrls[key] = obj.optString(key)
        }

        val hostMappings = ArrayList<HostMapping>()
        envObj.optJSONArray("hostMappings")?.let { arr ->
            for (i in 0 until arr.length()) {
                val m = arr.optJSONObject(i) ?: continue
                val from = m.optString("from")
                val to = m.optString("to")
                if (from.isNotEmpty() && to.isNotEmpty()) hostMappings.add(HostMapping(from, to))
            }
        }

        val featureFlags = LinkedHashMap<String, Boolean>()
        envObj.optJSONObject("featureFlags")?.let { obj ->
            for (key in obj.keys()) featureFlags[key] = obj.optBoolean(key)
        }

        val variables = LinkedHashMap<String, String>()
        envObj.optJSONObject("variables")?.let { obj ->
            for (key in obj.keys()) variables[key] = obj.optString(key)
        }

        val environment = EnvironmentSpec(
            name = envObj.optString("name", "unknown"),
            isProd = envObj.optBoolean("isProd", false),
            baseUrls = baseUrls,
            hostMappings = hostMappings,
            featureFlags = featureFlags,
            variables = variables,
            allowInsecureTLS = envObj.optBoolean("allowInsecureTLS", false),
        )

        val report = root.optJSONObject("report")?.let { r ->
            val url = r.optString("callbackUrl")
            val tok = r.optString("callbackToken")
            if (url.isNotEmpty()) ReportSpec(url, tok) else null
        }

        val expectedApp = root.optJSONObject("expectedApp")?.let { a ->
            ExpectedApp(
                android = a.optString("android").ifEmpty { null },
                ios = a.optString("ios").ifEmpty { null },
                harmony = a.optString("harmony").ifEmpty { null },
            )
        }

        return EnvironmentDescriptor(
            schemaVersion = root.optInt("schemaVersion", 1),
            runId = root.optString("runId"),
            environment = environment,
            report = report,
            expectedApp = expectedApp,
        )
    }

    fun snapshotOf(d: EnvironmentDescriptor, sdkVersion: String): EnvironmentSnapshot =
        EnvironmentSnapshot(
            name = d.environment.name,
            isProd = d.environment.isProd,
            baseUrls = d.environment.baseUrls,
            hostMappings = d.environment.hostMappings,
            featureFlags = d.environment.featureFlags,
            variables = d.environment.variables,
            sdkVersion = sdkVersion,
        )
}
