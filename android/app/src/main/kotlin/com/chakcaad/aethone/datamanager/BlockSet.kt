package com.chakcaad.aethone.datamanager

/// Smart Data Manager — the immutable enforcement snapshot one evaluation
/// publishes for the VPN path (pure JVM; docs/data-manager.md §4).
///
/// Phase 2 changes, each closing a real gap of the first version:
///  * keyed by the FULL uid (user id included), not the appId: the quota is
///    measured for the uid that PackageManager reports in this user, so a
///    same-named app of another user / work profile is a different identity
///    and is never blocked on this user's quota;
///  * every uid carries the NETWORK SCOPES of the rules that are over their
///    limit. The decision is made per flow against the network that is
///    current at THAT moment ([blocks] gets it from the network callback),
///    so on a Wi-Fi → mobile switch a Wi-Fi-exhausted rule stops blocking at
///    once and a mobile-exhausted one starts at once — no evaluation has to
///    run first, and no stale decision survives the transition. While the
///    network is unknown (between onLost and the next network) a
///    network-scoped block does not apply (fail-open: never a wrong block);
///    ANY-scope blocks always apply;
///  * [validUntil]: the next instant at which the evaluation could change
///    its answer (a window reset, a grant or pause ending, a profile
///    schedule edge, a custom period edge). Past it the snapshot blocks
///    nothing until a new evaluation publishes a fresh one, so a block can
///    never outlive its period even if the evaluation thread is late.
class BlockSet(
    private val scopes: Map<Int, Set<NetScope>>,
    val validUntil: Long,
) {
    companion object {
        val EMPTY = BlockSet(emptyMap(), 0)
    }

    val isEmpty: Boolean get() = scopes.isEmpty()
    val uids: Set<Int> get() = scopes.keys

    fun scopesOf(uid: Int): Set<NetScope> = scopes[uid] ?: emptySet()

    /// true = a new / open flow of [uid] must be refused now.
    fun blocks(uid: Int?, net: NetScope?, now: Long): Boolean {
        if (uid == null || uid < 0 || now >= validUntil) return false
        val s = scopes[uid] ?: return false
        for (scope in s) if (QuotaEvaluator.netMatches(scope, net)) return true
        return false
    }

    /// The uids that [blocks] on [net] but not on [before] (whose open flows
    /// must be revalidated when the network changes from [before] to [net]).
    fun newlyBlockedOn(net: NetScope?, before: NetScope?, now: Long): Set<Int> =
        scopes.keys.filterTo(HashSet()) { blocks(it, net, now) && !blocks(it, before, now) }

    /// Uids that [blocks] on [net] here but did not in [old] on the same net.
    fun addedSince(old: BlockSet, net: NetScope?, now: Long): Set<Int> =
        scopes.keys.filterTo(HashSet()) { blocks(it, net, now) && !old.blocks(it, net, now) }

    override fun toString(): String = "BlockSet($scopes, validUntil=$validUntil)"
}
