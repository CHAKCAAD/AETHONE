package com.chakcaad.aethone.net

/** Records every Builder call; can be told to throw on chosen calls. */
class RecordingSink(
    private val failOn: (String) -> Boolean = { false },
    private val installed: (String) -> Boolean = { true },
) : TunSink {
    val calls = ArrayList<String>()

    private fun rec(c: String) {
        if (failOn(c)) throw IllegalArgumentException("refused: $c")
        calls += c
    }

    override fun setSession(name: String) = rec("session:$name")
    override fun setMtu(mtu: Int) = rec("mtu:$mtu")
    override fun addAddress(address: String, prefix: Int) = rec("addr:$address/$prefix")
    override fun addRoute(address: String, prefix: Int) = rec("route:$address/$prefix")
    override fun addDnsServer(address: String) = rec("dns:$address")
    override fun addAllowedApplication(pkg: String) {
        if (!installed(pkg)) throw IllegalStateException("NameNotFound $pkg")
        rec("allow:$pkg")
    }
    override fun addDisallowedApplication(pkg: String) {
        if (!installed(pkg)) throw IllegalStateException("NameNotFound $pkg")
        rec("disallow:$pkg")
    }

    val v6Calls: List<String> get() = calls.filter { it.contains(':') && (it.contains("::") || it.contains("fdfe")) }
}

class FakeFacts(private val uids: Map<String, Int>) : PackageFacts {
    override fun uidOf(pkg: String): Int? = uids[pkg]
    override fun packagesForUid(uid: Int): List<String> = uids.filterValues { it == uid }.keys.toList()
}

/** A package that declares a sharedUserId whose siblings are invisible. */
class HiddenSiblingFacts(private val uids: Map<String, Int>, private val declared: Set<String>) : PackageFacts {
    override fun uidOf(pkg: String): Int? = uids[pkg]
    override fun packagesForUid(uid: Int): List<String> = uids.filterValues { it == uid }.keys.toList()
    override fun declaresSharedUid(pkg: String): Boolean = pkg in declared
}
