//! NWNAnalog passes engine bytes to the public CX inventory composer unchanged.
use cx_host::services::hud::inventory::compose_item_tooltip;

/// # Safety
/// Both inputs must be readable for their stated lengths. The output must
/// be writable for its capacity and disjoint from both inputs for this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nwn_inventory_tooltip(
    name: *const u8,
    name_len: usize,
    mode: i32,
    text: *const u8,
    text_len: usize,
    out: *mut u8,
    capacity: usize,
) -> usize {
    if out.is_null() || (name_len > 0 && name.is_null()) || (text_len > 0 && text.is_null()) {
        return usize::MAX;
    }
    let raw = if name_len == 0 { &[] } else { unsafe { std::slice::from_raw_parts(name, name_len) } };
    let extra = if text_len == 0 { &[] } else { unsafe { std::slice::from_raw_parts(text, text_len) } };
    compose_item_tooltip(raw, mode, extra, unsafe { std::slice::from_raw_parts_mut(out, capacity) })
}
