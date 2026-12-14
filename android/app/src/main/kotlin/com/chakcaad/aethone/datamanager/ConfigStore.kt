package com.chakcaad.aethone.datamanager

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/// Smart Data Manager — the user's configuration (rules, budgets, Data
/// Saver, exemptions, grants, alert log, notification texts) as ONE JSON
/// document in its own SharedPreferences file (`aethone_data_manager`).
///
/// Why one document: SharedPreferences writes a key with a temp file +
/// rename (and keeps a .bak while writing), so a crash mid-write leaves the
/// previous document, never half of it. Nothing here shares a file with
/// Traffic Analytics, Hybrid Routing or Family Shield.
///
/// Versioning: `v` = [VERSION]. A document from an older version is
/// migrated in code; the original is first copied to `config_prev`
/// (recoverable). A document that does not parse is kept under
/// `config_bad_<time>` and the store starts EMPTY with [degraded] set —
/// enforcement then stays off until the user saves a rule again (fail-safe:
/// no restriction from a config we could not read).
class ConfigStore(private val prefs: SharedPreferences) {
    companion object {
        const val VERSION = 1
        private const val TAG = "AethoneDM"
        private const val KEY = "config"
        const val PREFS = "aethone_data_manager"

        @Volatile private var instance: ConfigStore? = null
        fun get(context: Context): ConfigStore = instance ?: synchronized(this) {
            instance ?: ConfigStore(context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)).also { instance = it }
        }
    }

    data class Config(
        val rules: List<QuotaRule> = emptyList(),
        val budgets: List<Budget> = emptyList(),
        val saver: DataSaver.Settings = DataSaver.Settings(),
        val exempt: Set<String> = emptySet(),
        val grants: List<Grant> = emptyList(),
        val alertLog: Map<String, Long> = emptyMap(),
        val strings: Map<String, String> = emptyMap(),
        val nextGrantId: Long = 1,
        /// last block state per rule (history only records changes)
        val blockedRules: Set<String> = emptySet(),
        val lastProfile: String = "",
    )

    private val lock = Any()
    @Volatile var degraded: String? = null
        private set
    private var cache: Config? = null

    fun read(): Config = synchronized(lock) {
        cache?.let { return it }
        val raw = prefs.getString(KEY, null)
        val c = if (raw == null) Config() else try {
            val o = JSONObject(raw)
            val v = o.optInt("v", 0)
            if (v < VERSION) {
                prefs.edit().putString("config_prev", raw).commit()
                migrate(o, v)
            } else if (v > VERSION && !prefs.contains("config_newer")) {
                // a downgrade: this build decodes what it knows, and the
                // next write would drop keys a newer build added — keep the
                // newer document intact first (recoverable on re-upgrade)
                prefs.edit().putString("config_newer", raw).commit()
            }
            decode(o)
        } catch (t: Throwable) {
            Log.e(TAG, "config unreadable; kept as backup, enforcement off", t)
            prefs.edit().putString("config_bad_${System.currentTimeMillis()}", raw).commit()
            degraded = "config-unreadable"
            Config()
        }
        cache = c
        c
    }

    /// Atomic read-modify-write. Returns the stored config.
    fun update(f: (Config) -> Config): Config = synchronized(lock) {
        val next = f(read())
        val ok = prefs.edit().putString(KEY, encode(next).toString()).commit()
        if (!ok) throw IllegalStateException("config write failed")
        cache = next
        if (degraded != null && next.rules.isNotEmpty()) degraded = null
        next
    }

    /// v0 -> v1: nothing older exists in the field; the hook stays for the
    /// next schema change (add a branch, never drop unknown keys).
    private fun migrate(o: JSONObject, from: Int) {
        if (from < 1) o.put("v", 1)
    }

    // ---------------------------------------------------------------- codec --

    fun encode(c: Config): JSONObject = JSONObject().apply {
        put("v", VERSION)
        put("rules", JSONArray().apply { c.rules.forEach { put(ruleJson(it)) } })
        put("budgets", JSONArray().apply { c.budgets.forEach { put(budgetJson(it)) } })
        put("saver", saverJson(c.saver))
        put("exempt", JSONArray(c.exempt.toList()))
        put("grants", JSONArray().apply {
            c.grants.forEach {
                put(JSONObject().put("id", it.id).put("rule", it.ruleId).put("kind", it.kind).put("until", it.until)
                    .put("extra", it.extraBytes).put("created", it.createdAt))
            }
        })
        put("alertLog", JSONObject().apply { c.alertLog.forEach { (k, v) -> put(k, v) } })
        put("strings", JSONObject().apply { c.strings.forEach { (k, v) -> put(k, v) } })
        put("nextGrantId", c.nextGrantId)
        put("blockedRules", JSONArray(c.blockedRules.toList()))
        put("lastProfile", c.lastProfile)
    }

    fun decode(o: JSONObject): Config {
        val rules = ArrayList<QuotaRule>()
        o.optJSONArray("rules")?.let { a -> for (i in 0 until a.length()) ruleFrom(a.getJSONObject(i))?.let { rules += it } }
        val budgets = ArrayList<Budget>()
        o.optJSONArray("budgets")?.let { a -> for (i in 0 until a.length()) budgetFrom(a.getJSONObject(i))?.let { budgets += it } }
        val grants = ArrayList<Grant>()
        o.optJSONArray("grants")?.let { a ->
            for (i in 0 until a.length()) {
                val g = a.getJSONObject(i)
                grants += Grant(g.getLong("id"), g.getString("rule"), g.getString("kind"), g.getLong("until"), g.optLong("extra"), g.optLong("created"))
            }
        }
        return Config(
            rules = rules,
            budgets = budgets,
            saver = saverFrom(o.optJSONObject("saver")),
            exempt = strings(o.optJSONArray("exempt")).toSet(),
            grants = grants,
            alertLog = longMap(o.optJSONObject("alertLog")),
            strings = o.optJSONObject("strings")?.let { s -> s.keys().asSequence().associateWith { s.getString(it) } } ?: emptyMap(),
            nextGrantId = o.optLong("nextGrantId", 1),
            blockedRules = strings(o.optJSONArray("blockedRules")).toSet(),
            lastProfile = o.optString("lastProfile"),
        )
    }

    private fun strings(a: JSONArray?): List<String> = if (a == null) emptyList() else (0 until a.length()).map { a.getString(it) }
    private fun ints(a: JSONArray?): List<Int>? = if (a == null) null else (0 until a.length()).map { a.getInt(it) }
    private fun longMap(o: JSONObject?): Map<String, Long> = o?.keys()?.asSequence()?.associateWith { o.getLong(it) } ?: emptyMap()

    fun ruleJson(r: QuotaRule): JSONObject = JSONObject()
        .put("id", r.id).put("app", r.app).put("limit", r.limitBytes).put("period", r.period.name)
        .put("net", r.net.name).put("action", r.action.name).put("enabled", r.enabled)
        .put("startDay", r.startDay).put("weekStart", r.weekStart)
        .put("customFrom", r.customFrom).put("customTo", r.customTo)
        .put("thresholds", JSONArray(r.thresholds)).put("pausedUntil", r.pausedUntil)
        .put("createdAt", r.createdAt).put("updatedAt", r.updatedAt)
        .put("countFrom", r.countFrom).put("baseRx", r.baseRx).put("baseTx", r.baseTx)

    /// null for an unreadable rule (an unknown enum from a NEWER app version
    /// is skipped here but stays in the stored document until rewritten).
    fun ruleFrom(o: JSONObject): QuotaRule? = try {
        QuotaRule(
            id = o.getString("id"),
            app = o.getString("app"),
            limitBytes = o.getLong("limit"),
            period = PeriodKind.valueOf(o.getString("period")),
            net = NetScope.valueOf(o.optString("net", "ANY")),
            action = OverAction.valueOf(o.optString("action", "NOTIFY")),
            enabled = o.optBoolean("enabled", true),
            startDay = o.optInt("startDay", 1),
            weekStart = o.optInt("weekStart", java.util.Calendar.SATURDAY),
            customFrom = o.optLong("customFrom"),
            customTo = o.optLong("customTo"),
            thresholds = ints(o.optJSONArray("thresholds")) ?: QuotaRule.DEFAULT_THRESHOLDS,
            pausedUntil = o.optLong("pausedUntil"),
            createdAt = o.optLong("createdAt"),
            updatedAt = o.optLong("updatedAt"),
            countFrom = o.optLong("countFrom"),
            baseRx = o.optLong("baseRx"),
            baseTx = o.optLong("baseTx"),
        )
    } catch (_: Exception) { null }

    fun budgetJson(b: Budget): JSONObject = JSONObject()
        .put("net", b.net.name).put("limit", b.limitBytes).put("startDay", b.startDay)
        .put("enabled", b.enabled).put("thresholds", JSONArray(b.thresholds))
        .put("since", b.since).put("sinceRx", b.sinceRx).put("sinceTx", b.sinceTx)

    fun budgetFrom(o: JSONObject): Budget? = try {
        Budget(
            NetScope.valueOf(o.getString("net")), o.getLong("limit"), o.optInt("startDay", 1),
            o.optBoolean("enabled", true), ints(o.optJSONArray("thresholds")) ?: QuotaRule.DEFAULT_THRESHOLDS,
            since = o.optLong("since", 0), sinceRx = o.optLong("sinceRx", 0), sinceTx = o.optLong("sinceTx", 0),
        )
    } catch (_: Exception) { null }

    fun saverJson(s: DataSaver.Settings): JSONObject = JSONObject()
        .put("manual", s.manual).put("economyScalePct", s.economyScalePct)
        .put("autoEconomy", s.autoEconomy).put("autoEconomyPct", s.autoEconomyPct).put("autoEconomyNet", s.autoEconomyNet.name)
        .put("customs", JSONArray().apply {
            s.customs.forEach { put(JSONObject().put("id", it.id).put("name", it.name).put("scalePct", it.scalePct).put("enforce", it.enforce).put("earlyAlerts", it.earlyAlerts)) }
        })
        .put("schedules", JSONArray().apply {
            s.schedules.forEach { put(JSONObject().put("profile", it.profile).put("days", it.days).put("fromMin", it.fromMin).put("toMin", it.toMin).put("enabled", it.enabled)) }
        })

    fun saverFrom(o: JSONObject?): DataSaver.Settings {
        if (o == null) return DataSaver.Settings()
        val customs = ArrayList<DataSaver.Custom>()
        o.optJSONArray("customs")?.let { a ->
            for (i in 0 until a.length()) {
                val c = a.getJSONObject(i)
                customs += DataSaver.Custom(c.getString("id"), c.optString("name"), c.optInt("scalePct", 100), c.optBoolean("enforce", true), c.optBoolean("earlyAlerts", true))
            }
        }
        val sch = ArrayList<DataSaver.Schedule>()
        o.optJSONArray("schedules")?.let { a ->
            for (i in 0 until a.length()) {
                val c = a.getJSONObject(i)
                sch += DataSaver.Schedule(c.getString("profile"), c.optInt("days", 127), c.optInt("fromMin"), c.optInt("toMin"), c.optBoolean("enabled", true))
            }
        }
        return DataSaver.Settings(
            manual = o.optString("manual", DataSaver.BALANCED),
            economyScalePct = o.optInt("economyScalePct", 80),
            customs = customs,
            schedules = sch,
            autoEconomy = o.optBoolean("autoEconomy", false),
            autoEconomyPct = o.optInt("autoEconomyPct", 90),
            autoEconomyNet = runCatching { NetScope.valueOf(o.optString("autoEconomyNet", "MOBILE")) }.getOrDefault(NetScope.MOBILE),
        )
    }
}
