// Opt-in daytime battle. The offline build and the original rainy plaza
// keep their existing look, as do headless geometry tests without a URL.
const selection=new URLSearchParams(globalThis.location?.search).get('avenue')
export const avenue=selection===null?globalThis.document?.documentElement?.dataset?.arena==='avenue':selection==='1'
