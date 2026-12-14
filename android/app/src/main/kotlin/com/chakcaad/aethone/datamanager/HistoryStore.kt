package com.chakcaad.aethone.datamanager

import android.content.Context
import android.database.DatabaseErrorHandler
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/// Smart Data Manager — the change/alert history (`data_manager.db`, its
/// own file: Traffic Analytics' `traffic_analytics.db` is never opened or
/// migrated by this feature). One row per user change, release, alert or
/// block transition; never per packet or per flow. Kept 180 days / 5 000
/// rows. A corrupted file is RENAMED (data_manager.db.corrupt-<time>), not
/// deleted, and a fresh one is created: only history can be lost, never the
/// rules (they live in [ConfigStore]).
class HistoryStore private constructor(context: Context) :
    SQLiteOpenHelper(context.applicationContext, DB, null, 1, KeepCorrupt(context.applicationContext)) {

    companion object {
        const val DB = "data_manager.db"
        private const val TAG = "AethoneDM"
        private const val KEEP_MS = 180L * 86_400_000L
        private const val KEEP_ROWS = 5_000

        @Volatile private var instance: HistoryStore? = null
        fun get(context: Context): HistoryStore = instance ?: synchronized(this) {
            instance ?: HistoryStore(context).also { instance = it }
        }
    }

    private class KeepCorrupt(val ctx: Context) : DatabaseErrorHandler {
        override fun onCorruption(db: SQLiteDatabase) {
            Log.e(TAG, "history db corrupt; renamed, starting a new one")
            val path = db.path
            runCatching { db.close() }
            runCatching { File(path).renameTo(File("$path.corrupt-${System.currentTimeMillis()}")) }
            ctx.getSharedPreferences(ConfigStore.PREFS, Context.MODE_PRIVATE).edit()
                .putLong("history_corrupt_at", System.currentTimeMillis()).apply()
        }
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """CREATE TABLE event (
                 id INTEGER PRIMARY KEY AUTOINCREMENT, t INTEGER NOT NULL, kind TEXT NOT NULL,
                 rule TEXT, app TEXT, detail TEXT)""",
        )
        db.execSQL("CREATE INDEX event_app ON event(app, t)")
    }

    /// Future versions: additive ALTER/CREATE only (history must survive).
    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {}

    override fun onConfigure(db: SQLiteDatabase) {
        db.enableWriteAheadLogging()
    }

    data class Event(val kind: String, val rule: String?, val app: String?, val detail: String?)

    fun add(events: List<Event>, now: Long = System.currentTimeMillis()) {
        if (events.isEmpty()) return
        try {
            val db = writableDatabase
            db.beginTransaction()
            try {
                for (e in events) {
                    db.execSQL(
                        "INSERT INTO event(t, kind, rule, app, detail) VALUES (?,?,?,?,?)",
                        arrayOf<Any?>(now, e.kind, e.rule, e.app, e.detail),
                    )
                }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        } catch (t: Throwable) {
            // history is best-effort: a failed write never blocks evaluation
            Log.w(TAG, "history write failed", t)
        }
    }

    fun compact(now: Long = System.currentTimeMillis()) {
        try {
            val db = writableDatabase
            db.execSQL("DELETE FROM event WHERE t < ?", arrayOf<Any>(now - KEEP_MS))
            db.execSQL("DELETE FROM event WHERE id <= (SELECT max(id) FROM event) - $KEEP_ROWS")
        } catch (t: Throwable) {
            Log.w(TAG, "history compact failed", t)
        }
    }

    fun list(app: String?, limit: Int = 100): JSONArray {
        val out = JSONArray()
        try {
            val (where, args) = if (app.isNullOrEmpty()) "1=1" to emptyArray() else "app=?" to arrayOf(app)
            readableDatabase.rawQuery(
                "SELECT t, kind, rule, app, detail FROM event WHERE $where ORDER BY id DESC LIMIT ${limit.coerceIn(1, 1000)}",
                args,
            ).use { c ->
                while (c.moveToNext()) out.put(
                    JSONObject().put("t", c.getLong(0)).put("kind", c.getString(1))
                        .put("rule", c.getString(2) ?: JSONObject.NULL).put("app", c.getString(3) ?: JSONObject.NULL)
                        .put("detail", c.getString(4) ?: JSONObject.NULL),
                )
            }
        } catch (t: Throwable) {
            Log.w(TAG, "history read failed", t)
        }
        return out
    }
}
