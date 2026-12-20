(() => {
  const form = document.querySelector('#emision');
  const $ = s => form.querySelector(s);
  const lineas = $('#lineas'), pagos = $('#pagos');
  const moneda = n => '$' + (n / 100).toFixed(2);
  const centavos = input => Math.round((input.valueAsNumber || 0) * 100);
  const porcentaje = (base, input) => Math.round(base * centavos(input) / 10000);

  function calcular() {
    const t = {subtotal:0, descuento:0, base:0, gravado:0, iva:0, pagado:0};
    for (const fila of lineas.rows) {
      const [,cantidad,precio,desc,iva] = fila.querySelectorAll('input');
      const bruto = (cantidad.valueAsNumber || 0) * centavos(precio);
      const rebaja = porcentaje(bruto, desc);
      const neto = bruto - rebaja;
      t.subtotal += bruto;
      t.descuento += rebaja;
      t[centavos(iva) ? 'gravado' : 'base'] += neto;
      t.iva += porcentaje(neto, iva);
      fila.querySelector('output').value = moneda(neto);
    }
    for (const fila of pagos.children) {
      const monto = centavos(fila.querySelector('input'));
      fila.querySelector('select').required = monto > 0;
      t.pagado += monto;
    }
    t.total = t.subtotal - t.descuento + t.iva;
    t.saldo = t.total - t.pagado;
    for (const [k,v] of Object.entries(t)) $('#f-' + k).textContent = moneda(v);
    $('#f-saldo').classList.toggle('exceso', t.saldo < 0);
    lineas.querySelector('[name=precio]').setCustomValidity(t.total <= 0 ? 'El total debe ser positivo.' : '');
    pagos.querySelector('input').setCustomValidity(t.saldo < 0 ? 'Los pagos superan el total.' : '');
    $('#agregar').disabled = lineas.rows.length >= 100;
    $('#otro-pago').disabled = pagos.children.length >= 10;
  }
  function limpiar(fila) {
    for (const campo of fila.querySelectorAll('input,select')) {
      campo.value = ({cantidad:1,precio:'0.00',descuento_pct:0,iva_pct:0,pago:'0.00'})[campo.name] ?? '';
      campo.setCustomValidity('');
    }
  }
  function agregar(grupo) {
    const fila = grupo.firstElementChild.cloneNode(true);
    limpiar(fila);
    grupo.append(fila);
    fila.querySelector('input,select').focus();
    calcular();
  }
  $('#agregar').onclick = () => agregar(lineas);
  $('#otro-pago').onclick = () => agregar(pagos);
  form.addEventListener('click', e => {
    if (!e.target.matches('.quitar')) return;
    const fila = e.target.closest('tr,.pago');
    if (fila.parentElement.childElementCount === 1) limpiar(fila);
    else fila.remove();
    calcular();
  });
  $('#origen').onchange = e => {
    if (form.dataset.editado && !confirm('¿Reemplazar los datos del formulario por la selección?')) {
      e.target.value = e.target.querySelector('[selected]')?.value ?? e.target.options[0].value;
      return;
    }
    location.assign(e.target.value);
  };
  function cliente(datos) {
    const c = form.elements;
    c.destinatario.value = datos.nombre;
    c.identificacion.value = datos.cedula;
    c.telefono.value = datos.telefono || '';
    c.correo.value = datos.correo || '';
    c.direccion.value = '';
    $('#buscar-cliente').value = '';
    form.dataset.editado = '1';
  }
  $('#consumidor').onclick = () => cliente({nombre:'CONSUMIDOR FINAL',cedula:'9999999999999'});
  let opciones = new Map(), controlador;
  $('#buscar-cliente').oninput = async e => {
    controlador?.abort();
    const q = e.target.value.trim();
    if (opciones.has(q)) return cliente(opciones.get(q));
    if (q.length < 2) return;
    controlador = new AbortController();
    try {
      const r = await fetch('/sugerencias/clientes?q=' + encodeURIComponent(q),{signal:controlador.signal});
      const lista = await r.json();
      opciones = new Map(lista.map(c => [c.cedula + ' · ' + c.nombre,c]));
      $('#clientes').replaceChildren(...Array.from(opciones.keys(),k => new Option(k,k)));
    } catch (error) {
      if (error.name !== 'AbortError') e.target.placeholder = 'Introduce los datos manualmente';
    }
  };
  form.addEventListener('input', e => {
    if (e.target.id !== 'origen') form.dataset.editado = '1';
    calcular();
  });
  window.addEventListener('pageshow',calcular);
  calcular();
})();
