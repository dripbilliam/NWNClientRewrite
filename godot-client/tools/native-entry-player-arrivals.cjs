'use strict';

const MAX_RECEIPTS = 16;
const nowUsec = () => Number(process.hrtime.bigint() / 1000n);

function hasControlledModel(row, id, areaId) {
    return Number.isInteger(id) && row?.id === id && row.objectType === 5 && row.areaId === areaId
        && !row.replicationRemoved && Number.isInteger(row.appearance?.appearance)
        && Array.isArray(row.replicated?.position) && row.replicated.position.length >= 3
        && row.replicated.position.slice(0, 3).every(Number.isFinite);
}

function createEntryPlayerArrivals(now = nowUsec) {
    const receipts = [];
    function attach(connection) {
        let peerAreaOrdinal = 0;
        let measuredOrdinal = -1;
        let active = null;
        function peerIngress(bytes) {
            if (bytes[0] !== 80) return null;
            const major = bytes[1], minor = bytes[2];
            if (major === 4 && minor === 1) return {ordinal: ++peerAreaOrdinal, usec: now()};
            if (major !== 5 || (minor !== 1 && minor !== 2) || peerAreaOrdinal === 0 || measuredOrdinal === peerAreaOrdinal) return null;
            return {ordinal: peerAreaOrdinal, usec: now()};
        }
        function current(scope) {
            return active?.generation === scope.areaGeneration && active.areaId === scope.world.areaId ? active : null;
        }
        function delivery(scope, message, ingress) {
            const {world, areaGeneration: generation} = scope;
            if (message.kind === 'client-area') {
                active = {connection, generation, areaId: world.areaId, clock: 'host-monotonic-us'};
                if (ingress) active.areaPeerIngressUsec = ingress.usec;
                active.areaAppliedUsec = now();
                receipts.push(active);
                if (receipts.length > MAX_RECEIPTS) receipts.shift();
                return;
            }
            const row = current(scope);
            if (!row || !ingress || Object.hasOwn(row, 'controlledModelAppliedUsec')) return;
            const id = world.localObjectId;
            if (message.kind === 'object-control' && message.major === 5 && message.minor === 2 && message.objectId === id) {
                if (!Object.hasOwn(row, 'localControlPeerIngressUsec')) {
                    row.localControlObjectId = id;
                    row.localControlPeerIngressUsec = ingress.usec;
                }
            } else if (message.kind !== 'object-updates' || !message.records?.some(update =>
                update.id === id && ['create', 'appearance', 'update', 'player-state'].includes(update.action))) return;
            if (!hasControlledModel(world.registry.get(id), id, row.areaId)) return;
            row.controlledId = id;
            row.controlledModelPeerIngressUsec = ingress.usec;
            row.controlledModelAppliedUsec = now();
            measuredOrdinal = ingress.ordinal;
        }
        function areaReadyReceived(scope) {
            const row = current(scope);
            if (row && !Object.hasOwn(row, 'areaReadyHostReceivedUsec')) row.areaReadyHostReceivedUsec = now();
            return row;
        }
        function areaReadyPeerObserver(scope) {
            const row = current(scope);
            if (!row || !Object.hasOwn(row, 'areaReadyHostReceivedUsec')) return undefined;
            return (phase, usec) => {
                if (phase === 'submit' && !Object.hasOwn(row, 'areaReadyPeerSubmitUsec')) row.areaReadyPeerSubmitUsec = usec;
                if (phase === 'accepted' && !Object.hasOwn(row, 'areaReadyPeerAcceptedUsec')) row.areaReadyPeerAcceptedUsec = usec;
            };
        }
        function bridgeCandidate(scope, objects, serial) {
            const row = current(scope);
            if (!row || Object.hasOwn(row, 'controlledBridgeEnqueuedUsec')) return null;
            const id = scope.world.localObjectId;
            if (!objects.some(object => hasControlledModel(object, id, row.areaId))) return null;
            return {row, id, serial, startUsec: now()};
        }
        function bridgeEnqueued(candidate) {
            if (!candidate) return;
            const {row, id, serial, startUsec} = candidate;
            row.controlledBridgeId = id;
            row.controlledBridgeSerial = serial;
            row.controlledBridgeBeginUsec = startUsec;
            row.controlledBridgeEnqueuedUsec = now();
        }
        return {peerIngress, delivery, areaReadyReceived, areaReadyPeerObserver, bridgeCandidate, bridgeEnqueued};
    }
    return {receipts, attach};
}

module.exports = {createEntryPlayerArrivals};
