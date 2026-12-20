/* Búsquedas de registros con sugerencias y selección del identificador original. */
document.querySelectorAll('select[name="id_huesped"], select[name="id_habitacion"], select[name="id_empleado"], select[name="id_servicio"]').forEach((select, index) => {
  const options = Array.from(select.options).filter(option => option.value && !option.disabled);
  const input = document.createElement('input');
  const list = document.createElement('datalist');
  list.id = `registro-${index}`;
  input.setAttribute('list', list.id);
  input.setAttribute('aria-label', select.getAttribute('aria-label') || select.closest('.field')?.querySelector('label')?.textContent || 'Buscar registro');
  input.placeholder = 'Escribe para buscar…';
  input.autocomplete = 'off';
  input.required = select.required;
  const etiquetas = options.map(option => option.textContent.trim());
  const frecuencias = new Map();
  etiquetas.forEach(etiqueta => frecuencias.set(etiqueta, (frecuencias.get(etiqueta) || 0) + 1));
  const registros = options.map((option, i) => ({
    value: option.value,
    label: frecuencias.get(etiquetas[i]) > 1 ? `${etiquetas[i]} (#${option.value})` : etiquetas[i]
  }));
  let controladorRemoto, esperaRemota;
  const sugerir = registrosVisibles => list.replaceChildren(...registrosVisibles.map(registro => {
      const sugerencia = document.createElement('option');
      sugerencia.value = registro.label;
      return sugerencia;
  }));
  const sincronizar = () => {
    input.value = registros.find(registro => registro.value === select.value)?.label || '';
    input.setCustomValidity('');
    list.replaceChildren();
  };
  input.addEventListener('input', () => {
    clearTimeout(esperaRemota);
    controladorRemoto?.abort();
    const texto = input.value.trim().toLocaleLowerCase();
    sugerir(texto ? registros.filter(registro => registro.label.toLocaleLowerCase().includes(texto)).slice(0,12) : []);
    const opcion = registros.find(registro => registro.label === input.value);
    select.value = opcion?.value || '';
    input.setCustomValidity(input.value && !opcion ? 'Selecciona una de las sugerencias.' : '');
    if (select.name === 'id_huesped' && !opcion && texto) {
      esperaRemota = setTimeout(async () => {
        controladorRemoto = new AbortController();
        const actual = controladorRemoto;
        try {
          const respuesta = await fetch('/sugerencias/huespedes_id?q=' + encodeURIComponent(texto), {signal: actual.signal});
          if (!respuesta.ok || actual !== controladorRemoto || input.value.trim().toLocaleLowerCase() !== texto) return;
          const resultados = await respuesta.json();
          const remotos = resultados.map(item => ({value: String(item.valor),label:item.etiqueta}));
          for (const registro of remotos) {
            const conocido = registros.find(r => r.value === registro.value);
            if (!conocido) {
              registros.push(registro);
              select.add(new Option(registro.label, registro.value));
            } else {
              conocido.label = registro.label;
            }
          }
          sugerir(remotos);
        } catch (error) {
          if (error.name !== 'AbortError') sugerir([]);
        }
      }, 180);
    }
  });
  select.required = false;
  select.hidden = true;
  select.after(input, list);
  select.addEventListener('change', sincronizar);
  select.form?.addEventListener('reset', () => setTimeout(sincronizar, 0));
  sincronizar();
});

document.querySelectorAll('[data-busqueda]').forEach((input, index) => {
  const list = document.createElement('datalist');
  list.id = `busqueda-${index}`;
  input.setAttribute('list', list.id);
  input.autocomplete = 'off';
  input.after(list);
  let timer, controlador;
  input.addEventListener('input', () => {
    clearTimeout(timer);
    controlador?.abort();
    list.replaceChildren();
    if (!input.value.trim()) return;
    timer = setTimeout(async () => {
      controlador = new AbortController();
      try {
        const respuesta = await fetch(`/sugerencias/${input.dataset.busqueda}?q=${encodeURIComponent(input.value)}`, {signal: controlador.signal});
        if (!respuesta.ok) return;
        const sugerencias = await respuesta.json();
        list.replaceChildren(...sugerencias.map(item => {
          const opcion = document.createElement('option');
          opcion.value = item.valor;
          opcion.label = item.etiqueta;
          return opcion;
        }));
      } catch (error) {
        if (error.name !== 'AbortError') list.replaceChildren();
      }
    }, 200);
  });
});

document.querySelectorAll('.modal-backdrop').forEach(modal => {
  const panel = modal.querySelector('.modal-card');
  if (!panel) return;
  panel.setAttribute('role', 'dialog');
  panel.setAttribute('aria-modal', 'true');
  const titulo = panel.querySelector('h1,h2,h3');
  if (titulo) {
    titulo.id ||= modal.id + '-titulo';
    panel.setAttribute('aria-labelledby', titulo.id);
  }
  let anterior = null;
  const controles = () => Array.from(panel.querySelectorAll('button,input,select,textarea,a[href]'))
    .filter(elemento => !elemento.disabled && !elemento.hidden && elemento.type !== 'hidden' && elemento.getClientRects().length);
  new MutationObserver(() => {
    if (modal.classList.contains('abierto')) {
      anterior = document.activeElement;
      controles()[0]?.focus();
    } else {
      anterior?.focus();
      anterior = null;
    }
  }).observe(modal, {attributes:true,attributeFilter:['class']});
  modal.addEventListener('keydown', evento => {
    if (evento.key !== 'Tab') return;
    const botones = controles();
    if (!botones.length) return;
    if (evento.shiftKey && document.activeElement === botones[0]) {
      evento.preventDefault();
      botones.at(-1).focus();
    } else if (!evento.shiftKey && document.activeElement === botones.at(-1)) {
      evento.preventDefault();
      botones[0].focus();
    }
  });
});

document.querySelectorAll('form[method="post"]').forEach(form => {
  form.addEventListener('submit', evento => {
    if (evento.defaultPrevented || evento.submitter?.formTarget === '_blank') return;
    if (form.dataset.procesando) {
      evento.preventDefault();
      return;
    }
    form.dataset.procesando = '1';
    form.setAttribute('aria-busy','true');
  });
});
window.addEventListener('pageshow', () => document.querySelectorAll('form[data-procesando]').forEach(form => {
  delete form.dataset.procesando;
  form.removeAttribute('aria-busy');
}));

/* Selección visual de entrada y salida con disponibilidad diaria. */
document.querySelectorAll('form[data-calendario]').forEach(form => {
  const entrada = form.elements.entrada || form.elements.fecha_entrada;
  const salida = form.elements.salida || form.elements.fecha_salida;
  const personas = form.elements.personas || form.elements.num_huespedes;
  const tipo = form.elements.tipo;
  const hoy = form.dataset.hoy;
  const fechaLocal = texto => new Date(texto + 'T12:00:00');
  const iso = fecha => [fecha.getFullYear(), String(fecha.getMonth() + 1).padStart(2, '0'), String(fecha.getDate()).padStart(2, '0')].join('-');
  const inicioMes = fecha => new Date(fecha.getFullYear(), fecha.getMonth(), 1, 12);
  const sumarDias = (texto, n) => {
    const fecha = fechaLocal(texto); fecha.setDate(fecha.getDate() + n); return iso(fecha);
  };
  const formato = texto => texto ? fechaLocal(texto).toLocaleDateString('es-EC', {day:'numeric', month:'short', year:'numeric'}) : 'Por seleccionar';
  const noches = () => entrada.value && salida.value ? Math.round((fechaLocal(salida.value) - fechaLocal(entrada.value)) / 86400000) : 0;
  let mes = inicioMes(fechaLocal(entrada.value && entrada.value >= hoy ? entrada.value : hoy));
  let datos = {}, controlador, temporizador;
  const calendario = document.createElement('section');
  calendario.className = 'calendario-reserva';
  calendario.innerHTML = '<div class="calendario-cabecera"><button type="button" class="btn-outline" aria-label="Mes anterior">‹</button><strong>Selecciona tu estadía</strong><button type="button" class="btn-outline" aria-label="Mes siguiente">›</button></div><div class="calendario-meses"></div><div class="calendario-leyenda"><span><i class="punto agotado"></i> Agotado (0)</span><span><i class="punto pocos"></i> Pocas (1–5)</span><span><i class="punto amplios"></i> Disponibles (6+)</span></div><div class="calendario-resumen"><div><small>Entrada</small><strong data-resumen="entrada"></strong></div><div><small>Salida</small><strong data-resumen="salida"></strong></div><div><small>Estadía</small><strong data-resumen="noches"></strong></div><button type="button" class="btn-outline" data-limpiar>Limpiar fechas</button></div><p class="nota" data-aviso aria-live="polite"></p><p class="nota" data-estado aria-live="polite"></p>';
  form.prepend(calendario);
  const meses = calendario.querySelector('.calendario-meses');
  const aviso = calendario.querySelector('[data-aviso]');
  const estado = calendario.querySelector('[data-estado]');
  const intervalo = document.createElement('p');
  intervalo.className = 'nota';
  intervalo.setAttribute('aria-live', 'polite');
  calendario.append(intervalo);
  let consultaIntervalo, ultimaConsulta;
  const botones = calendario.querySelectorAll('.calendario-cabecera button');
  const enviar = form.querySelector('button[type="submit"]');
  entrada.closest('.field').hidden = true;
  salida.closest('.field').hidden = true;
  entrada.type = salida.type = 'hidden';
  const nocheAgotada = fin => {
    if (!entrada.value || !fin || fin <= entrada.value || noches() > 30) return false;
    for (let fecha = entrada.value; fecha < fin; fecha = sumarDias(fecha, 1)) {
      if (datos[fecha] === 0) return true;
    }
    return false;
  };
  async function verificarIntervalo() {
    const parametros = new URLSearchParams({entrada: entrada.value, salida: salida.value,
      personas: personas?.value || '1', tipo: tipo?.value || ''});
    const consulta = parametros.toString();
    if (consulta === ultimaConsulta) return;
    ultimaConsulta = consulta;
    consultaIntervalo?.abort();
    intervalo.textContent = '';
    if (!entrada.value || noches() < 1 || noches() > 30) return;
    consultaIntervalo = new AbortController();
    const actual = consultaIntervalo;
    try {
      const respuesta = await fetch('/disponibilidad-intervalo?' + consulta, {signal: actual.signal});
      if (!respuesta.ok || actual !== consultaIntervalo) return;
      const resultado = await respuesta.json();
      if (actual !== consultaIntervalo) return;
      intervalo.textContent = resultado.libres === 1 ? 'Una habitación libre durante toda la estadía.'
        : resultado.libres + ' habitaciones libres durante toda la estadía.';
    } catch (error) {
      if (error.name !== 'AbortError') intervalo.textContent = 'Consulta el intervalo para comprobar la disponibilidad.';
    }
  }
  function dibujar(foco) {
    foco = foco || (meses.contains(document.activeElement) ? document.activeElement.dataset.fecha : null);
    meses.replaceChildren();
    botones[0].disabled = mes <= inicioMes(fechaLocal(hoy));
    for (let i = 0; i < 2; i++) {
      const fechaMes = new Date(mes.getFullYear(), mes.getMonth() + i, 1, 12);
      const bloque = document.createElement('div');
      const titulo = document.createElement('h3');
      titulo.textContent = fechaMes.toLocaleDateString('es-EC', {month:'long',year:'numeric'});
      const dias = document.createElement('div');
      dias.className = 'calendario-dias';
      bloque.append(titulo, dias);
      meses.append(bloque);
      for (const dia of ['Lun','Mar','Mié','Jue','Vie','Sáb','Dom']) {
        const etiqueta = document.createElement('span'); etiqueta.textContent = dia; dias.append(etiqueta);
      }
      for (let j = 0; j < (fechaMes.getDay() + 6) % 7; j++) dias.append(document.createElement('span'));
      const cantidad = new Date(fechaMes.getFullYear(), fechaMes.getMonth() + 1, 0).getDate();
      for (let dia = 1; dia <= cantidad; dia++) {
        const fecha = iso(new Date(fechaMes.getFullYear(), fechaMes.getMonth(), dia, 12));
        const libres = datos[fecha];
        const boton = document.createElement('button');
        boton.type = 'button'; boton.dataset.fecha = fecha;
        const eligiendoSalida = entrada.value && !salida.value && fecha > entrada.value;
        boton.disabled = fecha < hoy || (libres === 0 && !eligiendoSalida);
        const numero = document.createElement('strong'); numero.textContent = dia;
        const cuenta = document.createElement('small');
        cuenta.textContent = fecha < hoy ? '' : libres === undefined ? '—' : libres + ' libres';
        boton.append(numero, cuenta);
        if (libres !== undefined && fecha >= hoy) boton.classList.add(libres === 0 ? 'agotado' : libres <= 5 ? 'pocos' : 'amplios');
        boton.classList.toggle('rango', !!entrada.value && !!salida.value && fecha >= entrada.value && fecha <= salida.value);
        boton.classList.toggle('extremo', fecha === entrada.value || fecha === salida.value);
        boton.setAttribute('aria-pressed', String(fecha === entrada.value || fecha === salida.value));
        boton.setAttribute('aria-label', fechaLocal(fecha).toLocaleDateString('es-EC', {dateStyle:'full'}) +
          (libres === undefined ? ', disponibilidad desconocida' : ', ' + libres + ' habitaciones libres') +
          (eligiendoSalida && libres === 0 ? ', permitido como salida' : ''));
        boton.addEventListener('click', () => {
          if (!eligiendoSalida) { entrada.value = fecha; salida.value = ''; }
          else {
            const duracion = Math.round((fechaLocal(fecha) - fechaLocal(entrada.value)) / 86400000);
            if (duracion > 30) { aviso.textContent = 'Selecciona una estadía de hasta 30 noches.'; return; }
            if (nocheAgotada(fecha)) { aviso.textContent = 'El período incluye una noche agotada. Elige una salida anterior.'; return; }
            salida.value = fecha;
          }
          dibujar(fecha);
        });
        dias.append(boton);
      }
    }
    calendario.querySelector('[data-resumen="entrada"]').textContent = formato(entrada.value);
    calendario.querySelector('[data-resumen="salida"]').textContent = formato(salida.value);
    calendario.querySelector('[data-resumen="noches"]').textContent = noches() ? noches() + (noches() === 1 ? ' noche' : ' noches') : '—';
    const valido = entrada.value >= hoy && noches() > 0 && noches() <= 30 && !nocheAgotada(salida.value);
    if (enviar) enviar.disabled = !valido;
    aviso.textContent = !entrada.value ? 'Elige el día de entrada.' : datos[entrada.value] === 0 ? 'La noche de entrada está agotada. Elige otra fecha.' : !salida.value ? 'Elige el día de salida. La última fecha no cuenta como noche.' : valido ? 'Fechas seleccionadas. Consulta las habitaciones libres durante toda la estadía.' : 'Cambia el período para continuar.';
    if (foco) meses.querySelector('[data-fecha="' + foco + '"]')?.focus();
    verificarIntervalo();
  }
  async function cargar() {
    controlador?.abort();
    controlador = new AbortController();
    const pendiente = controlador;
    const desde = iso(mes);
    const hasta = iso(new Date(mes.getFullYear(), mes.getMonth() + 2, 1, 12));
    const parametros = new URLSearchParams({desde, hasta, personas: personas?.value || '1', tipo: tipo?.value || ''});
    estado.textContent = 'Consultando disponibilidad…';
    try {
      const respuesta = await fetch('/calendario-disponibilidad?' + parametros, {signal: pendiente.signal});
      if (!respuesta.ok) throw new Error('No disponible');
      const respuestaDatos = await respuesta.json();
      if (pendiente !== controlador) return;
      Object.assign(datos, respuestaDatos);
      estado.textContent = 'Disponibilidad por noche según tus filtros.';
      dibujar();
    } catch (error) {
      if (error.name !== 'AbortError' && pendiente === controlador) {
        estado.textContent = 'No se pudo cargar la disponibilidad. Puedes seleccionar fechas y realizar la consulta.';
      }
    }
  }
  function cambiarMes(n) {
    mes = new Date(mes.getFullYear(), mes.getMonth() + n, 1, 12);
    dibujar(); cargar();
  }
  botones[0].addEventListener('click', () => cambiarMes(-1));
  botones[1].addEventListener('click', () => cambiarMes(1));
  calendario.querySelector('[data-limpiar]').addEventListener('click', () => { entrada.value = salida.value = ''; dibujar(); });
  for (const filtro of [personas,tipo].filter(Boolean)) filtro.addEventListener('input', () => {
    clearTimeout(temporizador); controlador?.abort(); datos = {}; dibujar();
    temporizador = setTimeout(cargar, 180);
  });
  dibujar(); cargar();
});
