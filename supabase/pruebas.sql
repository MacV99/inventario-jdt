-- Pruebas de inventario.sql. Correr en una base de PRUEBA (nunca en la real): crean y borran datos.
-- Necesita lo mínimo de Supabase (auth.users, auth.uid(), roles anon/authenticated) y arranque.sql.
\set ON_ERROR_STOP 1
\set QUIET 1

-- Ayudantes: actuar como alguien y esperar un error
create or replace function public.t_espera_error(p_sql text, p_msg text) returns void language plpgsql as $$
begin
  execute p_sql;
  raise exception 'FALLA: se esperaba el error «%» y no hubo error', p_msg;
exception when others then
  if sqlerrm not like '%' || p_msg || '%' then raise exception 'FALLA: se esperaba «%», llegó «%»', p_msg, sqlerrm; end if;
end $$;
grant execute on function public.t_espera_error(text, text) to anon, authenticated;
create or replace function public.t_ok(p boolean, p_que text) returns void language plpgsql as $$
begin
  if not coalesce(p, false) then raise exception 'FALLA: %', p_que; end if;
  raise notice 'OK  %', p_que;
end $$;
grant execute on function public.t_ok(boolean, text) to anon, authenticated;


-- Solo para estas pruebas: dejar leer las tablas para buscar ids (se quita en la prueba 15)
grant usage on schema inventario to authenticated;
grant select on all tables in schema inventario to authenticated;
alter role authenticated bypassrls;

-- 1. Sin sesión no entra nadie
set role anon;
select t_espera_error('select public.inv_datos()', 'permission denied');
reset role;
select t_ok(true, 'anónimo no puede leer');

-- 2. Usuario del call center sin acceso al inventario
insert into auth.users (id, email, raw_app_meta_data) values ('00000000-0000-0000-0000-00000000000c', 'jheiner@jdt.local', '{}');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000c', false);
set role authenticated;
select t_espera_error('select public.inv_datos()', 'No tienes acceso');
reset role;
select t_ok(true, 'usuario del call center sin acceso no entra');

-- 3. Superadmin arma lo básico
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
set role authenticated;
select t_ok((public.inv_datos()->'yo'->>'rol') = 'superadmin', 'MacV es superadmin');
select t_ok(jsonb_array_length(public.inv_datos()->'metodos_pago') = 6, 'trae 6 métodos de pago');
select t_espera_error($q$select public.inv_guardar('bodegas', '{"nombre":"Bodega Lima","ciudad":"Lima","pais":"Perú"}')$q$, 'no está en Países');
select t_espera_error($q$select public.inv_guardar('paises', '{"nombre":"Perú","moneda":"PEN"}')$q$, 'cuántos pesos');
select public.inv_guardar('paises', '{"nombre":"Perú","moneda":"PEN","tasa":1100}');
select t_espera_error($q$select public.inv_guardar('paises', '{"nombre":"perú","moneda":"PEN","tasa":1}')$q$, 'Ya existe ese país');
select public.inv_guardar('bodegas', '[{"nombre":"Bodega Bogotá","ciudad":"Bogotá","pais":"Colombia"},{"nombre":"Bodega Lima","ciudad":"Lima","pais":"Perú"}]');
select public.inv_guardar('productos', '[{"codigo":"LIB-001","nombre":"Libro","precios":{"Colombia":60000,"Perú":60}},{"codigo":"KIT-001","nombre":"Kit","precios":{"Colombia":120000}}]');
select t_ok((select p->'precios' = '{"Colombia": 60000, "Perú": 60}'::jsonb from jsonb_array_elements(public.inv_datos()->'productos') p where p->>'codigo' = 'LIB-001'), 'cada país con su precio');
select t_espera_error($q$select public.inv_guardar('productos', '{"codigo":"KIT-001","nombre":"Kit","precios":{"Chile":5}}')$q$, 'no está en Países');
select t_espera_error(format($q$select public.inv_guardar('productos', '{"id":"%s","codigo":"lib-001","nombre":"Kit"}')$q$, (select id from inventario.productos where codigo = 'KIT-001')), 'Ya hay un producto');
-- mismo código sin id = actualiza (carga desde Excel)
select public.inv_guardar('productos', '{"codigo":"LIB-001","nombre":"Libro Método JDT"}');
reset role;
select t_ok((select count(*) = 2 from inventario.productos), 'el código repetido actualiza, no duplica');
select t_ok((select nombre = 'Libro Método JDT' from inventario.productos where codigo = 'LIB-001'), 'nombre actualizado');
-- desde el formulario de crear (nuevo): avisa en vez de pisar el que ya existe
set role authenticated;
select t_espera_error($q$select public.inv_guardar('productos', '{"nuevo":true,"codigo":"lib-001","nombre":"Otro"}')$q$, 'Ya hay un producto');
select t_espera_error($q$select public.inv_guardar('bodegas', '{"nuevo":true,"nombre":"bodega lima","ciudad":"Cusco","pais":"Perú"}')$q$, 'Ya existe una bodega');
select t_espera_error(format($q$select public.inv_guardar('bodegas', '{"id":"%s","nombre":"Bodega Bogotá"}')$q$, (select id from inventario.bodegas where nombre = 'Bodega Lima')), 'Ya existe una bodega');
reset role;
select t_ok((select ciudad = 'Lima' from inventario.bodegas where nombre = 'Bodega Lima'), 'crear con un nombre repetido no pisa la bodega');

-- 4. Compras: costo promedio (una en USD)
set role authenticated;
select public.inv_registrar(jsonb_build_object('tipo','compra','destino_id',(select id from inventario.bodegas where nombre='Bodega Bogotá'),
  'proveedor_nuevo','Editorial Andina','items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',10,'valor_unitario',20000))));
select public.inv_registrar(jsonb_build_object('tipo','compra','destino_id',(select id from inventario.bodegas where nombre='Bodega Bogotá'),
  'proveedor_nuevo','editorial andina','moneda','USD','tasa',4000,'items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',10,'valor_unitario',7.5))));
reset role;
select t_ok((select count(*) = 1 from inventario.proveedores), 'proveedor nuevo no se duplica');
select t_ok((select costo_promedio = 25000 from inventario.producto_costos c join inventario.productos p on p.id = c.producto_id where p.codigo='LIB-001'), 'costo promedio 25.000 (20.000 y 30.000)');
select t_ok((select cantidad = 20 from inventario.stock), 'stock 20 en Bogotá');

-- 5. Crear usuarios
set role authenticated;
select public.inv_usuario_crear('{"usuario":"carlos","nombre":"Carlos Rojas","password":"clave-segura","rol":"monitor","ciudad":"Bogotá","pais":"Colombia"}');
-- jheiner ya existe en el call center: se vincula sin contraseña nueva
select public.inv_usuario_crear('{"usuario":"sinlugar","nombre":"Sin Lugar","password":"luna47","rol":"monitor"}');
select t_ok(not exists (select 1 from inventario.bodegas b join inventario.perfiles p on p.id = b.monitor_id where p.usuario = 'sinlugar'), 'monitor nuevo sin país ni ciudad: sin maleta todavía');
select public.inv_usuario_cambiar(jsonb_build_object('id',(select id from inventario.perfiles where usuario='sinlugar'),'pais','Colombia','ciudad','Cali'));
select t_ok(exists (select 1 from inventario.bodegas b join inventario.perfiles p on p.id = b.monitor_id where p.usuario = 'sinlugar' and b.ciudad = 'Cali'), 'después se le da su maleta');
select t_ok((public.inv_usuario_crear('{"usuario":"jheiner","nombre":"Jheiner P","rol":"monitor","ciudad":"Lima","pais":"Perú"}')->>'existente')::boolean, 'usuario del call center se vincula (misma contraseña)');
select t_espera_error($q$select public.inv_usuario_crear('{"usuario":"leidy","nombre":"Leidy","rol":"admin"}')$q$, 'ya está en el inventario');
select t_espera_error($q$select public.inv_usuario_crear('{"usuario":"Ana María","nombre":"Ana María","password":"12345678","rol":"monitor","pais":"Colombia"}')$q$, 'sin espacios');
select t_espera_error($q$select public.inv_usuario_crear('{"usuario":"ana","nombre":"Ana Díaz","password":"123","rol":"monitor","pais":"Colombia"}')$q$, 'al menos 6');
select t_ok((select x->>'clave' = 'clave-segura' from jsonb_array_elements(public.inv_datos()->'perfiles') x where x->>'usuario' = 'carlos'), 'el admin ve la contraseña del monitor nuevo');
select t_ok((select x->>'clave' is null from jsonb_array_elements(public.inv_datos()->'perfiles') x where x->>'usuario' = 'jheiner'), 'la del call center no se ve');
reset role;
select t_ok(exists (select 1 from public.profiles where email = 'jheiner@jdt.local'), 'el perfil de jheiner en el call center sigue igual');
select t_ok((select raw_app_meta_data->>'sistema' = 'inventario' from auth.users where email = 'carlos@jdt.local'), 'carlos queda marcado como del inventario');
select t_ok(not exists (select 1 from public.profiles where email = 'carlos@jdt.local'), 'carlos NO tiene perfil en el call center');
select t_ok(exists (select 1 from public.profiles where email = 'leidy@jdt.local'), 'el perfil de leidy en el call center sigue igual');
select t_ok((select count(*) = 1 from inventario.bodegas where tipo = 'monitor' and nombre = 'Maleta Carlos Rojas'), 'carlos tiene su maleta');

-- 6. Admin (leidy) no crea admins ni toca a otros admins
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', false);
set role authenticated;
select t_espera_error($q$select public.inv_usuario_crear('{"usuario":"german","nombre":"German X","password":"12345678","rol":"admin"}')$q$, 'Solo el superadmin');
select t_espera_error($q$select public.inv_usuario_cambiar(jsonb_build_object('id','00000000-0000-0000-0000-00000000000a','activo',false))$q$, 'no se cambia aquí');
select t_espera_error($q$select public.inv_usuario_cambiar(jsonb_build_object('id','00000000-0000-0000-0000-00000000000b','password','otra-clave-1'))$q$, 'no se cambia aquí');
-- 7. Entrega a la maleta de carlos
select public.inv_registrar(jsonb_build_object('tipo','entrega','origen_id',(select id from inventario.bodegas where nombre='Bodega Bogotá'),
  'destino_id',(select id from inventario.bodegas where nombre='Maleta Carlos Rojas'),'items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',5))));
reset role;
select t_ok((select cantidad = 15 from inventario.stock s join inventario.bodegas b on b.id = s.bodega_id where b.nombre = 'Bodega Bogotá'), 'Bogotá queda con 15');

-- 8. Monitor vende de su maleta
select set_config('request.jwt.claim.sub', (select id::text from auth.users where email = 'carlos@jdt.local'), false);
set role authenticated;
select t_ok(public.inv_datos()->'costos' = '{}'::jsonb, 'monitor no ve costos');
select t_ok((select bool_and((i->>'costo_unitario')::numeric = 0) from jsonb_array_elements(public.inv_datos()->'movimientos') m, jsonb_array_elements(m->'items') i), 'monitor no ve costo en los movimientos');
select t_ok(jsonb_array_length(public.inv_datos()->'bodegas') = 1, 'monitor solo ve su maleta');
select t_ok(jsonb_array_length(public.inv_datos()->'proveedores') = 0, 'monitor no ve proveedores');
select t_espera_error(format($q$select public.inv_registrar('{"tipo":"venta","origen_id":"%s","curso":"Bogotá","items":[{"producto_id":"%s","cantidad":2,"valor_unitario":60000}]}')$q$,
  (select id from inventario.bodegas where nombre='Maleta Carlos Rojas'), (select id from inventario.productos where codigo='LIB-001')), 'cómo pagó');
select t_espera_error(format($q$select public.inv_registrar('{"tipo":"venta","origen_id":"%s","metodo_pago_id":1,"items":[{"producto_id":"%s","cantidad":6,"valor_unitario":60000}]}')$q$,
  (select id from inventario.bodegas where nombre='Maleta Carlos Rojas'), (select id from inventario.productos where codigo='LIB-001')), 'No hay suficiente');
select t_espera_error(format($q$select public.inv_registrar('{"tipo":"venta","origen_id":"%s","metodo_pago_id":1,"items":[{"producto_id":"%s","cantidad":1,"valor_unitario":60000}]}')$q$,
  (select id from inventario.bodegas where nombre='Bodega Bogotá'), (select id from inventario.productos where codigo='LIB-001')), 'ventas de tu maleta');
select public.inv_registrar(format('{"tipo":"venta","origen_id":"%s","metodo_pago_id":2,"curso":"Bogotá 7-8 nov","items":[{"producto_id":"%s","cantidad":5,"valor_unitario":60000}]}',
  (select id from inventario.bodegas where nombre='Maleta Carlos Rojas'), (select id from inventario.productos where codigo='LIB-001'))::jsonb);
select t_espera_error('select public.inv_anular(1001)', 'No tienes permiso');
reset role;
select t_ok(not exists (select 1 from inventario.stock s join inventario.bodegas b on b.id = s.bodega_id where b.tipo = 'monitor'), 'maleta vacía: la fila en 0 se borró');
select t_ok((select costo_unitario = 25000 from inventario.movimiento_items i join inventario.movimientos m on m.id = i.movimiento_id where m.tipo='venta'), 'la venta guarda el costo del momento');
select t_ok((select moneda = 'COP' and tasa = 1 from inventario.movimientos where tipo='venta'), 'venta en Colombia va en pesos');

-- 9. Venta en oficina (desde bodega, por un admin)
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', false);
set role authenticated;
select public.inv_registrar(format('{"tipo":"venta","origen_id":"%s","metodo_pago_id":5,"items":[{"producto_id":"%s","cantidad":1,"valor_unitario":60000}]}',
  (select id from inventario.bodegas where nombre='Bodega Bogotá'), (select id from inventario.productos where codigo='LIB-001'))::jsonb);
-- 10. Anular: la entrega ya se vendió → no deja; la venta sí
select t_espera_error(format('select public.inv_anular(%s)', (select id from inventario.movimientos where tipo='entrega')), 'ya salió');
select public.inv_anular((select id from inventario.movimientos where tipo='venta' and origen_id = (select id from inventario.bodegas where nombre='Maleta Carlos Rojas')));
select t_espera_error(format('select public.inv_anular(%s)', (select id from inventario.movimientos where tipo='venta' and anulado)), 'ya está anulado');
reset role;
select t_ok((select cantidad = 5 from inventario.stock s join inventario.bodegas b on b.id = s.bodega_id where b.tipo = 'monitor'), 'al anular la venta vuelven 5 a la maleta');

-- 11. Varios movimientos juntos: si uno falla, no queda ninguno
set role authenticated;
select t_espera_error(format($q$select public.inv_registrar('[{"tipo":"ajuste_entrada","destino_id":"%1$s","items":[{"producto_id":"%2$s","cantidad":3}]},{"tipo":"ajuste_salida","origen_id":"%1$s","items":[{"producto_id":"%2$s","cantidad":999}]}]')$q$,
  (select id from inventario.bodegas where nombre='Bodega Lima'), (select id from inventario.productos where codigo='LIB-001')), 'No hay suficiente');
reset role;
select t_ok(not exists (select 1 from inventario.stock s join inventario.bodegas b on b.id = s.bodega_id where b.nombre = 'Bodega Lima'), 'todo o nada: el ajuste no quedó');

-- 12. Anular compra devuelve el costo anterior
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
set role authenticated;
select public.inv_registrar(jsonb_build_object('tipo','compra','destino_id',(select id from inventario.bodegas where nombre='Bodega Lima'),
  'proveedor_id',(select id from inventario.proveedores limit 1),'items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',20,'valor_unitario',40000))));
select public.inv_anular((select max(id) from inventario.movimientos));
reset role;
select t_ok((select round(costo_promedio) = 25000 from inventario.producto_costos c join inventario.productos p on p.id = c.producto_id where p.codigo='LIB-001'), 'anular la compra deja el costo en 25.000');

-- 13. Bodega con mercancía no se desactiva
set role authenticated;
select t_espera_error(format($q$select public.inv_guardar('bodegas', '{"id":"%s","activa":false}')$q$, (select id from inventario.bodegas where nombre='Bodega Bogotá')), 'todavía tiene mercancía');
-- 14. Contraseñas y acceso
select public.inv_usuario_cambiar(jsonb_build_object('id',(select id from inventario.perfiles where usuario='carlos'),'password','nueva-clave-9'));
select t_ok((select x->>'clave' = 'nueva-clave-9' from jsonb_array_elements(public.inv_datos()->'perfiles') x where x->>'usuario' = 'carlos'), 'la contraseña nueva queda a la vista');
select t_espera_error($q$select public.inv_usuario_cambiar(jsonb_build_object('id','00000000-0000-0000-0000-00000000000b','password','nueva-clave-9'))$q$, 'call center');
select public.inv_usuario_cambiar(jsonb_build_object('id',(select id from inventario.perfiles where usuario='carlos'),'activo',false));
reset role;
select set_config('request.jwt.claim.sub', (select id::text from auth.users where email = 'carlos@jdt.local'), false);
set role authenticated;
select t_espera_error('select public.inv_datos()', 'No tienes acceso');
reset role;
select t_ok(true, 'monitor desactivado ya no entra');

-- 17. Venta en otro país: va en su moneda y con su tasa; el dinero del monitor también
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
set role authenticated;
select public.inv_registrar(jsonb_build_object('tipo','ajuste_entrada','destino_id',(select id from inventario.bodegas where nombre='Bodega Lima'),
  'items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',4))));
-- aunque la página mande otra moneda, la venta va en la del país
select public.inv_registrar(jsonb_build_object('tipo','venta','origen_id',(select id from inventario.bodegas where nombre='Bodega Lima'),'metodo_pago_id',1,
  'moneda','COP','tasa',1,'items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',2,'valor_unitario',60))));
select public.inv_pago(jsonb_build_object('bodega_id',(select id from inventario.bodegas where nombre='Maleta Jheiner P'),'valor',120));
select public.inv_guardar('paises', '{"id":"Perú","nombre":"Peru","moneda":"PEN","tasa":1150}');
select t_espera_error($q$select public.inv_guardar('paises', '{"id":"Colombia","nombre":"Colombia","moneda":"COP","tasa":5}')$q$, 'tasa');
reset role;
select t_ok((select moneda = 'PEN' and tasa = 1100 from inventario.movimientos where tipo='venta' and origen_id = (select id from inventario.bodegas where nombre='Bodega Lima')), 'venta en Perú va en soles con su tasa');
select t_ok((select moneda = 'PEN' from inventario.pagos), 'el dinero del monitor de Perú va en soles');
select t_ok((select fecha = (now() at time zone 'America/Bogota')::date from inventario.pagos), 'el pago queda con la fecha de Colombia');
select t_ok((select bool_and(fecha = (now() at time zone 'America/Bogota')::date) from inventario.movimientos where origen_id = (select id from inventario.bodegas where nombre='Bodega Lima')), 'la venta sin fecha queda con la de Colombia');
select t_ok((select count(*) = 2 from inventario.bodegas where pais = 'Peru') and exists (select 1 from inventario.precios where pais = 'Peru'), 'renombrar el país cambia bodegas y precios');
select t_ok((select tasa = 1 from inventario.paises where nombre = 'Colombia'), 'el peso siempre vale 1');

-- 15. Nadie entra a las tablas directo
revoke select on all tables in schema inventario from authenticated;
alter role authenticated nobypassrls;
set role authenticated;
select t_espera_error('select * from inventario.productos', 'permission denied');
select t_espera_error('select inventario.yo()', 'permission denied');
reset role;
select t_ok(true, 'las tablas y funciones internas están cerradas');

-- 16. Métodos de pago editables
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
set role authenticated;
select public.inv_guardar('metodos_pago', '{"nombre":"Tarjeta Visa"}');
select t_espera_error($q$select public.inv_guardar('metodos_pago', '{"nombre":"tarjeta visa"}')$q$, 'Ya existe');
reset role;
select t_ok((select count(*) = 7 from inventario.metodos_pago), 'método de pago agregado');
-- 16b. Métodos de pago por país (2026-11-11): el mismo nombre puede estar en dos países; la venta solo acepta los de su país
select public.inv_guardar('metodos_pago', '{"nombre":"Yape","pais":"Colombia"}');
select t_espera_error($q$select public.inv_guardar('metodos_pago', '{"nombre":"yape","pais":"Colombia"}')$q$, 'Ya existe');
select public.inv_guardar('metodos_pago', '{"nombre":"Yape"}');
select t_ok((select count(*) = 2 from inventario.metodos_pago where nombre = 'Yape'), 'mismo nombre en dos países');
select t_ok((select bool_and(m ? 'pais') from jsonb_array_elements(public.inv_datos()->'metodos_pago') m), 'los métodos traen su país');
select public.inv_guardar('metodos_pago', '{"nombre":"Plin","pais":"Peru"}');
select t_espera_error(format($q$select public.inv_registrar('{"tipo":"venta","origen_id":"%s","metodo_pago_id":%s,"items":[{"producto_id":"%s","cantidad":1,"valor_unitario":60000}]}')$q$,
  (select id from inventario.bodegas where nombre='Bodega Bogotá'), (select id from inventario.metodos_pago where nombre='Plin'), (select id from inventario.productos where codigo='LIB-001')), 'cómo pagó');
select t_ok(true, 'en Colombia no se puede vender con un método de Perú');

-- 16c. Compra sin costo (2026-11-11): entra la mercancía y el costo promedio no cambia
create temp table t_costo as select costo_promedio from inventario.producto_costos c join inventario.productos p on p.id = c.producto_id where p.codigo='LIB-001';
select public.inv_registrar(jsonb_build_object('tipo','compra','destino_id',(select id from inventario.bodegas where nombre='Bodega Bogotá'),
  'proveedor_nuevo','Sin proveedor','items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',4,'valor_unitario',0))));
select t_ok((select c.costo_promedio = (select costo_promedio from t_costo) from inventario.producto_costos c join inventario.productos p on p.id = c.producto_id where p.codigo='LIB-001'), 'compra sin costo no cambia el costo promedio');
select public.inv_anular((select max(id) from inventario.movimientos where tipo = 'compra'));
select t_ok((select c.costo_promedio = (select costo_promedio from t_costo) from inventario.producto_costos c join inventario.productos p on p.id = c.producto_id where p.codigo='LIB-001'), 'anular la compra sin costo tampoco lo cambia');

-- 17. De maleta a maleta (2026-11-11)
select public.inv_registrar(jsonb_build_object('tipo','entrega','origen_id',(select id from inventario.bodegas where nombre='Bodega Bogotá'),
  'destino_id',(select id from inventario.bodegas where nombre='Maleta Carlos Rojas'),'items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',2))));
create temp table t_antes as select coalesce((select cantidad from inventario.stock s join inventario.bodegas b on b.id = s.bodega_id join inventario.productos p on p.id = s.producto_id
  where b.nombre = 'Maleta Jheiner P' and p.codigo = 'LIB-001'), 0) as n;
select public.inv_registrar(jsonb_build_object('tipo','entre_maletas','origen_id',(select id from inventario.bodegas where nombre='Maleta Carlos Rojas'),
  'destino_id',(select id from inventario.bodegas where nombre='Maleta Jheiner P'),'items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',2))));
select t_ok((select s.cantidad = (select n from t_antes) + 2 from inventario.stock s join inventario.bodegas b on b.id = s.bodega_id join inventario.productos p on p.id = s.producto_id
  where b.nombre = 'Maleta Jheiner P' and p.codigo = 'LIB-001'), 'pasan 2 de la maleta de carlos a la de jheiner');
select t_espera_error(format($q$select public.inv_registrar('{"tipo":"entre_maletas","origen_id":"%1$s","destino_id":"%1$s","items":[{"producto_id":"%2$s","cantidad":1}]}')$q$,
  (select id from inventario.bodegas where nombre='Maleta Jheiner P'), (select id from inventario.productos where codigo='LIB-001')), 'no corresponden');
select t_espera_error(format($q$select public.inv_registrar('{"tipo":"entre_maletas","origen_id":"%s","destino_id":"%s","items":[{"producto_id":"%s","cantidad":1}]}')$q$,
  (select id from inventario.bodegas where nombre='Bodega Bogotá'), (select id from inventario.bodegas where nombre='Maleta Jheiner P'), (select id from inventario.productos where codigo='LIB-001')), 'no corresponden');
select t_ok(true, 'entre maletas: no a la misma ni desde una bodega');

-- 18. Un pago mal escrito se anula y deja de contar
select public.inv_pago_anular((select (p->>'id')::bigint from jsonb_array_elements(public.inv_datos()->'pagos') p limit 1));
select t_ok((select (p->>'anulado')::boolean from jsonb_array_elements(public.inv_datos()->'pagos') p limit 1), 'pago anulado');
select t_espera_error($q$select public.inv_pago_anular(1)$q$, 'ya está anulado');
select t_espera_error($q$select public.inv_pago_anular(999)$q$, 'ya está anulado');

-- 19. El monitor recibe también los productos desactivados (puede tener uno en la maleta)
select public.inv_guardar('productos', (select jsonb_build_object('id', p->>'id', 'codigo', p->>'codigo', 'nombre', p->>'nombre', 'activo', false)
  from jsonb_array_elements(public.inv_datos()->'productos') p where p->>'codigo' = 'KIT-001'));
reset role;
select set_config('request.jwt.claim.sub', (select id::text from inventario.perfiles where rol = 'monitor' and activo limit 1), false);
set role authenticated;
select t_ok(exists (select 1 from jsonb_array_elements(public.inv_datos()->'productos') p where p->>'codigo' = 'KIT-001'), 'el monitor ve el producto desactivado');
select t_espera_error($q$select public.inv_pago_anular(1)$q$, 'No tienes permiso');
reset role;

-- 20. Bodeguero (2026-11-17): jefe de una bodega. Lo crea un admin; mueve solo lo de su bodega.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', false);
select t_espera_error($q$select public.inv_usuario_crear('{"usuario":"pedro","nombre":"Pedro Ortiz","password":"clave-segura","rol":"bodeguero"}')$q$, 'Elige su bodega');
select public.inv_usuario_crear(jsonb_build_object('usuario','pedro','nombre','Pedro Ortiz','password','clave-segura','rol','bodeguero',
  'bodega_id',(select id from inventario.bodegas where nombre='Bodega Lima')));
select t_ok((select rol = 'bodeguero' and bodega_id = (select id from inventario.bodegas where nombre='Bodega Lima') from inventario.perfiles where usuario='pedro'), 'admin crea un bodeguero con su bodega');
select set_config('request.jwt.claim.sub', (select id::text from inventario.perfiles where usuario='pedro'), false);
select t_ok((public.inv_datos()->'yo'->>'bodega_id') = (select id::text from inventario.bodegas where nombre='Bodega Lima'), 'el bodeguero sabe cuál es su bodega');
select t_ok(public.inv_datos()->'costos' = '{}'::jsonb and jsonb_array_length(public.inv_datos()->'pagos') = 0
  and jsonb_array_length(public.inv_datos()->'proveedores') = 0 and jsonb_array_length(public.inv_datos()->'perfiles') = 1, 'el bodeguero no ve costos, dinero, proveedores ni usuarios');
select public.inv_registrar(jsonb_build_object('tipo','compra','destino_id',(select id from inventario.bodegas where nombre='Bodega Lima'),'proveedor_nuevo','Sin proveedor',
  'items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',10))));
select t_ok((select bool_and(s->>0 = (select id::text from inventario.bodegas where nombre='Bodega Lima')) from jsonb_array_elements(public.inv_datos()->'stock') s), 'el bodeguero solo ve el stock de su bodega');
select t_ok((select bool_and(m->>'origen_id' = b or m->>'destino_id' = b) from jsonb_array_elements(public.inv_datos()->'movimientos') m,
  (select id::text b from inventario.bodegas where nombre='Bodega Lima') x), 'el bodeguero solo ve movimientos de su bodega');
select public.inv_registrar(jsonb_build_object('tipo','entrega','origen_id',(select id from inventario.bodegas where nombre='Bodega Lima'),
  'destino_id',(select id from inventario.bodegas where nombre='Maleta Jheiner P'),'items',jsonb_build_array(jsonb_build_object('producto_id',(select id from inventario.productos where codigo='LIB-001'),'cantidad',2))));
select t_espera_error(format($q$select public.inv_registrar('{"tipo":"ajuste_entrada","destino_id":"%s","items":[{"producto_id":"%s","cantidad":1}]}')$q$,
  (select id from inventario.bodegas where nombre='Bodega Bogotá'), (select id from inventario.productos where codigo='LIB-001')), 'de tu bodega');
select t_espera_error(format($q$select public.inv_registrar('{"tipo":"traslado","origen_id":"%s","destino_id":"%s","items":[{"producto_id":"%s","cantidad":1}]}')$q$,
  (select id from inventario.bodegas where nombre='Bodega Bogotá'), (select id from inventario.bodegas where nombre='Bodega Lima'), (select id from inventario.productos where codigo='LIB-001')), 'de tu bodega');
select t_espera_error(format($q$select public.inv_registrar('{"tipo":"venta","origen_id":"%s","metodo_pago_id":1,"items":[{"producto_id":"%s","cantidad":1,"valor_unitario":60}]}')$q$,
  (select id from inventario.bodegas where nombre='Bodega Lima'), (select id from inventario.productos where codigo='LIB-001')), 'de tu bodega');
select t_espera_error('select public.inv_anular(1001)', 'No tienes permiso');
select t_espera_error($q$select public.inv_usuario_crear('{"usuario":"otro","nombre":"Otro X","password":"12345678","rol":"monitor","pais":"Colombia"}')$q$, 'No tienes permiso');
select t_espera_error($q$select public.inv_guardar('productos', '{"codigo":"X-1","nombre":"X"}')$q$, 'No tienes permiso');
select t_ok(true, 'el bodeguero no mueve otras bodegas, no vende, no anula ni crea');
-- el admin le cambia la bodega; no lo puede hacer admin; el superadmin sí (y queda sin bodega)
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000b', false);
select public.inv_usuario_cambiar(jsonb_build_object('id',(select id from inventario.perfiles where usuario='pedro'),'bodega_id',(select id from inventario.bodegas where nombre='Bodega Bogotá')));
select t_ok((select bodega_id = (select id from inventario.bodegas where nombre='Bodega Bogotá') from inventario.perfiles where usuario='pedro'), 'admin cambia la bodega del bodeguero');
select t_espera_error(format($q$select public.inv_usuario_cambiar('{"id":"%s","bodega_id":"%s"}')$q$, (select id from inventario.perfiles where usuario='pedro'),
  (select id from inventario.bodegas where nombre='Maleta Jheiner P')), 'Elige su bodega');
select t_espera_error(format($q$select public.inv_usuario_cambiar('{"id":"%s","rol":"admin"}')$q$, (select id from inventario.perfiles where usuario='pedro')), 'Solo el superadmin');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
select public.inv_usuario_cambiar(jsonb_build_object('id',(select id from inventario.perfiles where usuario='pedro'),'rol','admin'));
select t_ok((select rol = 'admin' and bodega_id is null from inventario.perfiles where usuario='pedro'), 'al pasar a admin queda sin bodega');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
create temp table t_env as select gen_random_uuid() as id, (select id from inventario.bodegas where nombre = 'Maleta Jheiner P') as maleta, (select id from inventario.productos where codigo = 'LIB-001') as prod;
select public.inv_registrar(jsonb_build_object('tipo','ajuste_entrada','destino_id',(select id from inventario.bodegas where nombre='Bodega Bogotá'),'items',jsonb_build_array(jsonb_build_object('producto_id',(select prod from t_env),'cantidad',5))));
select public.inv_registrar(jsonb_build_object('tipo','entrega','origen_id',(select id from inventario.bodegas where nombre='Bodega Bogotá'),'destino_id',(select maleta from t_env),'items',jsonb_build_array(jsonb_build_object('producto_id',(select prod from t_env),'cantidad',5))));
create temp table t_venta as select jsonb_build_object('tipo','venta','origen_id',maleta,'metodo_pago_id',1,'envio',id,'items',jsonb_build_array(jsonb_build_object('producto_id',prod,'cantidad',1,'valor_unitario',90))) as p from t_env;
create temp table t_r1 as select public.inv_registrar((select p from t_venta)) as r;
create temp table t_n as select count(*) as n from inventario.movimientos;
create temp table t_r2 as select public.inv_registrar((select p from t_venta)) as r;
select t_ok((select count(*) from inventario.movimientos) = (select n from t_n), 'repetir el mismo envío no vende dos veces');
select t_ok((select r->'ids' from t_r1) = (select r->'ids' from t_r2), 'el envío repetido devuelve la misma venta');
select t_espera_error(format('select public.inv_registrar(%L)', (select jsonb_set(p, '{nota}', '"otra"') from t_venta)), 'sí quedó guardado');
select public.inv_registrar((select p - 'envio' from t_venta));
select t_ok((select count(*) from inventario.movimientos) = (select n + 1 from t_n), 'dos ventas iguales de verdad quedan las dos');
create temp table t_e2 as select gen_random_uuid() as id;
select t_espera_error(format('select public.inv_registrar(%L)', (select jsonb_set(jsonb_set(p, '{envio}', to_jsonb((select id from t_e2))), '{items,0,cantidad}', '999') from t_venta)), 'No hay suficiente');
select public.inv_registrar((select jsonb_set(p, '{envio}', to_jsonb((select id from t_e2))) from t_venta));
select t_ok((select count(*) from inventario.movimientos) = (select n + 2 from t_n), 'un envío rechazado se puede corregir y guardar');
create temp table t_np as select count(*) as n from inventario.pagos;
create temp table t_pago as select jsonb_build_object('bodega_id',(select maleta from t_env),'valor',7,'envio',gen_random_uuid()) as p;
select public.inv_pago((select p from t_pago));
select public.inv_pago((select p from t_pago));
select t_ok((select count(*) from inventario.pagos) = (select n + 1 from t_np), 'repetir el envío no cuenta dos veces el pago');
create temp table t_curso as select jsonb_build_object('fecha','2026-12-01','ciudad','Prueba envío','pais','Colombia','envio',gen_random_uuid()) as p;
select public.inv_curso((select p from t_curso));
select public.inv_curso((select p from t_curso));
select t_ok((select count(*) = 1 from inventario.cursos where ciudad = 'Prueba envío'), 'repetir el envío no crea dos cursos');
select public.inv_usuario_cambiar(jsonb_build_object('id',(select monitor_id from inventario.bodegas where id = (select maleta from t_env)),'pais','Colombia','ciudad','Bogotá'));
select public.inv_pago(jsonb_build_object('bodega_id',(select maleta from t_env),'valor',11,'moneda','PEN'));
select t_ok((select moneda = 'PEN' from inventario.pagos order by id desc limit 1), 'la maleta que cambió de país paga lo viejo en su moneda');
select public.inv_pago(jsonb_build_object('bodega_id',(select maleta from t_env),'valor',12));
select t_ok((select moneda = 'COP' from inventario.pagos order by id desc limit 1), 'sin decir moneda va en la del país de ahora');
select t_espera_error(format('select public.inv_pago(%L)', jsonb_build_object('bodega_id',(select maleta from t_env),'valor',1,'moneda','BOB')), 'no tiene ventas en BOB');
create temp table t_caja as select c.id from inventario.cajas c join inventario.bodegas b on b.id = c.bodega_id where b.nombre = 'Bodega Lima';
create temp table t_ent as select jsonb_build_object('tipo','entrada','destino_id',(select id from t_caja),'valor_destino',13,'moneda_destino','USD','monitor_id',(select maleta from t_env),'moneda_monitor','PEN','envio',gen_random_uuid()) as p;
select public.inv_dinero((select p from t_ent));
select public.inv_dinero((select p from t_ent));
select t_ok((select count(*) = 1 and min(moneda) = 'PEN' from inventario.pagos where valor = 13), 'por caja también: una sola vez y en la moneda vieja');
select t_ok((select relrowsecurity from pg_class where oid = 'inventario.envios'::regclass) and not has_table_privilege('authenticated', 'inventario.envios', 'select'), 'la tabla de envíos está cerrada');

\echo TODAS LAS PRUEBAS PASARON
