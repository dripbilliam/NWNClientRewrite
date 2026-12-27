// Installed local Chapter 1 only. Keep the server's area order, including the
// controlled character, hidden creatures and repeated names. CX does the walk.
import assert from 'node:assert/strict';

export async function chatAreaInputs(session) {
  const me = session.player;
  async function nameOf(o) {
    const words = [];
    for (const loc of [o.authored.FirstName, o.authored.LastName]) {
      if (!loc) continue;
      const text = loc.entries?.[0]?.text ??
        (loc.strRef === 0xffffffff ? '' : await session.talkTable.getString(loc.strRef));
      if (text) words.push(text);
    }
    return words.join(' ');
  }
  async function visit(area, anchor) {
    const map = Array.from(session.areas.values()).find(a => a.resRef === area);
    const actors = () => map.objects.map(id => session.registry.get(id)).filter(o => o?.objectType === 5);
    let arrival;
    for (const o of actors()) if (await nameOf(o) === anchor) { arrival = o.position; break; }
    assert.ok(arrival);
    await session.enterArea(area, [...arrival]);
    assert.equal(session.currentArea, map);
    const rows = [];
    for (const o of actors()) {
      assert.equal(o.areaId, me.areaId);
      if (o !== me) await session.combat.updatePerception(me, o, 1);
      rows.push({id:o.id, name:await nameOf(o), visible:!!session.commands.GetObjectSeen([o.id,me.id]),
        position:[...o.position]});
    }
    assert.ok(rows.some(r => r.id === me.id && r.visible && r.name === me.name));
    assert.ok(rows.some(r => r.visible && r.name === anchor));
    assert.ok(rows.some(r => !r.visible));
    return {area:map.id, self:me.id, position:[...me.position], rows};
  }

  const first = await visit('map_m1q1d', 'Graxx');
  const away = await visit('thepeninsula', 'Militia Soldier');
  const second = await visit('map_m1q1d', 'Merchant');
  for (const scene of [first, second]) {
    assert.ok(scene.rows.some(r => r.name === 'Grimgnaw' && !r.visible));
    assert.ok(scene.rows.filter(r => r.name === 'Mercenary' && r.visible).length > 1);
    assert.ok(scene.rows.some(r => r.name === 'Merchant' && r.visible));
  }
  assert.notEqual(away.area, first.area);
  assert.notDeepEqual(first.position, second.position);
  return [first, second, away];
}