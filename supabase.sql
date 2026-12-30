-- A FONDO: base de datos para dos jugadores (versión 3).
-- Pégalo entero en Supabase > SQL Editor y pulsa Run.
-- Sirve para instalar de cero y para actualizar versiones anteriores.
-- Se puede ejecutar más de una vez: no borra salas ni respuestas.
-- Al terminar muestra tu CLAVE DE CREACIÓN, que sirve para crear salas.

begin;

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- Las tablas viven en un esquema privado que la API no publica.
-- La web solo puede usar las funciones af_*, que comprueban quién llama.
create schema if not exists afondo;
revoke all on schema afondo from public, anon, authenticated;

create table if not exists afondo.config (
  id boolean primary key default true check (id),
  clave text not null
);
insert into afondo.config (clave)
values (substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))
on conflict do nothing;

create table if not exists afondo.salas (
  id text primary key,
  creada timestamptz not null default now(),
  turno smallint not null default 1,
  invitacion text,                       -- huella, no el código
  n1 text not null, n2 text,
  t1 text not null, t2 text,             -- huellas de los accesos
  l1 smallint not null, l2 smallint,
  d1 boolean not null default false, d2 boolean not null default false
);
alter table afondo.salas add column if not exists version bigint not null default 1;
alter table afondo.salas add column if not exists re_codigo text;       -- reentrada: huella
alter table afondo.salas add column if not exists re_lado smallint;
alter table afondo.salas add column if not exists re_fin timestamptz;

create table if not exists afondo.usuarios (
  usuario text primary key,
  sala text not null references afondo.salas on delete cascade,
  lado smallint not null,
  clave text not null,                   -- bcrypt
  recuperacion text not null,            -- huella
  fallos int not null default 0,
  bloqueado timestamptz,
  creado timestamptz not null default now(),
  unique (sala, lado)
);
create table if not exists afondo.sesiones (
  id text primary key,                   -- huella
  sala text not null references afondo.salas on delete cascade,
  lado smallint not null,
  creada timestamptz not null default now()
);
create index if not exists sesiones_sala on afondo.sesiones (sala, lado);

create table if not exists afondo.rondas (
  id bigint generated always as identity primary key,
  sala text not null references afondo.salas on delete cascade,
  tipo text not null,
  autor smallint not null,
  estado text not null default 'abierta',
  creada timestamptz not null default now(),
  cerrada timestamptz
);
create unique index if not exists rondas_abiertas on afondo.rondas (sala, tipo) where estado = 'abierta';

create table if not exists afondo.preguntas (
  id bigint generated always as identity primary key,
  sala text not null references afondo.salas on delete cascade,
  q jsonb not null,
  autor smallint not null,
  dia date,                              -- solo en la pregunta del día
  estado text not null default 'abierta',
  creada timestamptz not null default now(),
  cerrada timestamptz,
  a1 jsonb, a2 jsonb, r1 text, r2 text,
  acierto smallint,
  unique (sala, dia)
);
alter table afondo.preguntas add column if not exists ronda bigint references afondo.rondas on delete cascade;
create index if not exists preguntas_ronda on afondo.preguntas (ronda);

create table if not exists afondo.notas (
  id bigint generated always as identity primary key,
  pregunta bigint not null references afondo.preguntas on delete cascade,
  autor smallint not null,
  texto text not null,
  creada timestamptz not null default now()
);
create index if not exists notas_pregunta on afondo.notas (pregunta);

create table if not exists afondo.planes (
  id bigint generated always as identity primary key,
  sala text not null references afondo.salas on delete cascade,
  autor smallint not null,
  titulo text not null,
  cat text not null default 'otro',
  fecha date, enlace text, nota text,
  g1 boolean not null default false, g2 boolean not null default false,
  m1 text, m2 text,
  origen text,
  creado timestamptz not null default now(),
  hecho timestamptz,
  unique (sala, origen)
);
create table if not exists afondo.premios (
  id bigint generated always as identity primary key,
  sala text not null references afondo.salas on delete cascade,
  autor smallint not null,
  texto text not null,
  grande boolean not null default false,
  hito int,
  ganado timestamptz, cobrado timestamptz,
  creado timestamptz not null default now()
);
create unique index if not exists premios_hito on afondo.premios (sala, hito) where hito is not null;
create table if not exists afondo.capsulas (
  id bigint generated always as identity primary key,
  sala text not null references afondo.salas on delete cascade,
  autor smallint not null,
  texto text not null,
  abre date not null,
  creada timestamptz not null default now()
);

-- versión 3
alter table afondo.config add column if not exists vapid_pub text;
alter table afondo.config add column if not exists vapid_priv text;
alter table afondo.config add column if not exists llave text not null default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
alter table afondo.salas add column if not exists pausa boolean not null default false;
alter table afondo.preguntas add column if not exists padre bigint references afondo.preguntas on delete cascade;
alter table afondo.preguntas add column if not exists x1 boolean not null default false;  -- fuera de ¿Te acuerdas?
alter table afondo.preguntas add column if not exists x2 boolean not null default false;
create unique index if not exists preguntas_hilo on afondo.preguntas (padre, autor) where padre is not null;

create table if not exists afondo.dias (                 -- días en que cada persona ha jugado
  sala text not null references afondo.salas on delete cascade,
  lado smallint not null, dia date not null,
  primary key (sala, lado, dia)
);
create table if not exists afondo.memoria (
  sala text not null references afondo.salas on delete cascade,
  lado smallint not null, dia date not null,
  puntos smallint not null, total smallint not null,
  primary key (sala, lado, dia)
);
create table if not exists afondo.suscripciones (
  id bigint generated always as identity primary key,
  sala text not null references afondo.salas on delete cascade,
  lado smallint not null,
  endpoint text not null unique, p256dh text not null, auth text not null,
  creada timestamptz not null default now()
);
create table if not exists afondo.avisos (
  sala text not null references afondo.salas on delete cascade,
  lado smallint not null,
  hora smallint,                                         -- recordatorio diario; vacío = ninguno
  pend text, ultimo timestamptz, recordado date,
  primary key (sala, lado)
);

do $$ declare t text; begin
  foreach t in array array['config','salas','usuarios','sesiones','rondas','preguntas','notas','planes','premios','capsulas','dias','memoria','suscripciones','avisos'] loop
    execute format('alter table afondo.%I enable row level security', t);
  end loop;
end $$;
revoke all on all tables in schema afondo from public, anon, authenticated;

-- ---------- ayudas internas ----------
create or replace function afondo.huella(x text) returns text
language sql immutable set search_path = '' as
$$ select encode(sha256(convert_to(coalesce(x, ''), 'UTF8')), 'hex') $$;

create or replace function afondo.codigo() returns text
language sql volatile set search_path = '' as
$$ select replace(gen_random_uuid()::text, '-', '') $$;

create or replace function afondo.hoy() returns date
language sql stable set search_path = '' as
$$ select (now() at time zone 'Europe/Madrid')::date $$;

create or replace function afondo.quien(p_sala text, p_token text) returns smallint
language plpgsql stable set search_path = '' as $$
declare s afondo.salas; h text := afondo.huella(p_token); v smallint;
begin
  select * into s from afondo.salas where id = p_sala;
  if s.id is null then raise exception 'Esta sala ya no existe.'; end if;
  if s.t1 = h then return 1; end if;
  if s.t2 = h then return 2; end if;
  select lado into v from afondo.sesiones where id = h and sala = p_sala;
  if v is not null then return v; end if;
  raise exception 'Este acceso no es válido.';
end $$;

-- Igual que quien(), pero pone en fila los cambios de una misma sala.
create or replace function afondo.entrar(p_sala text, p_token text) returns smallint
language plpgsql volatile set search_path = '' as $$
declare yo smallint;
begin
  perform 1 from afondo.salas where id = p_sala for update;
  yo := afondo.quien(p_sala, p_token);
  perform set_config('afondo.yo', yo::text, true);       -- lo leen los avisos
  update afondo.avisos set pend = null where sala = p_sala and lado = yo and pend is not null;
  return yo;
end $$;

create or replace function afondo.nombre(x text) returns text
language plpgsql immutable set search_path = '' as $$
begin
  x := left(btrim(coalesce(x, '')), 30);
  if x = '' then raise exception 'Escribe tu nombre.'; end if;
  return x;
end $$;

create or replace function afondo.nivel(x int) returns smallint
language plpgsql immutable set search_path = '' as $$
begin
  if x is null or x < 1 or x > 5 then raise exception 'Nivel no válido.'; end if;
  return x;
end $$;

create or replace function afondo.comprobar_clave(x text) returns void
language plpgsql immutable set search_path = '' as $$
begin
  if length(coalesce(x, '')) < 8 then raise exception 'La contraseña necesita 8 caracteres o más.'; end if;
  if octet_length(x) > 72 then raise exception 'La contraseña es demasiado larga.'; end if;
end $$;

create or replace function afondo.sesion(p_sala text, p_lado smallint) returns text
language plpgsql volatile set search_path = '' as $$
declare v text := afondo.codigo();
begin
  delete from afondo.sesiones where id in (
    select id from afondo.sesiones where sala = p_sala and lado = p_lado order by creada desc offset 19);
  insert into afondo.sesiones (id, sala, lado) values (afondo.huella(v), p_sala, p_lado);
  return v;
end $$;

-- Invalida todos los accesos de una persona.
create or replace function afondo.expulsar(p_sala text, p_lado smallint) returns void
language plpgsql volatile set search_path = '' as $$
begin
  delete from afondo.sesiones where sala = p_sala and lado = p_lado;
  delete from afondo.suscripciones where sala = p_sala and lado = p_lado;
  if p_lado = 1 then update afondo.salas set t1 = afondo.huella(afondo.codigo()) where id = p_sala;
  else update afondo.salas set t2 = afondo.huella(afondo.codigo()) where id = p_sala; end if;
end $$;

create or replace function afondo.cod_recuperacion() returns text
language sql volatile set search_path = '' as
$$ select upper(substr(c, 1, 4) || '-' || substr(c, 5, 4) || '-' || substr(c, 9, 4) || '-' || substr(c, 14, 4)) from (select afondo.codigo() c) x $$;

create or replace function afondo.limpiar_cod(x text) returns text
language sql immutable set search_path = '' as
$$ select upper(regexp_replace(coalesce(x, ''), '[^0-9A-Fa-f]', '', 'g')) $$;

-- Preguntas contestadas por los dos. Un Relámpago entero cuenta como una.
create or replace function afondo.cuenta(p_sala text) returns int
language sql stable set search_path = '' as $$
  select (select count(*) from afondo.preguntas p left join afondo.rondas r on r.id = p.ronda
          where p.sala = p_sala and p.estado = 'cerrada' and r.tipo is distinct from 'relampago')::int
       + (select count(*) from afondo.rondas where sala = p_sala and tipo = 'relampago' and estado = 'cerrada')::int
$$;

-- Cada cambio sube la versión, y la web solo descarga la sala cuando cambia.
create or replace function afondo.sube() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' then update afondo.salas set version = version + 1 where id = old.sala;
  else update afondo.salas set version = version + 1 where id = new.sala; end if;
  return null;
end $$;
create or replace function afondo.sube_nota() returns trigger
language plpgsql set search_path = '' as $$
begin
  update afondo.salas s set version = version + 1 from afondo.preguntas p where p.id = new.pregunta and s.id = p.sala;
  return null;
end $$;
create or replace function afondo.sube_sala() returns trigger
language plpgsql set search_path = '' as $$
begin new.version := greatest(new.version, old.version + 1); return new; end $$;

do $$ declare t text; begin
  foreach t in array array['usuarios','rondas','preguntas','planes','premios','capsulas','dias','memoria'] loop
    execute format('create or replace trigger sube after insert or update or delete on afondo.%I for each row execute function afondo.sube()', t);
  end loop;
end $$;
create or replace trigger sube after insert on afondo.notas for each row execute function afondo.sube_nota();
create or replace trigger sube before update on afondo.salas for each row execute function afondo.sube_sala();

-- Apunta el día jugado y deja preparado el aviso para la otra persona.
create or replace function afondo.avisa(p_sala text, p_tipo text) returns void
language plpgsql set search_path = '' as $$
declare yo smallint := nullif(current_setting('afondo.yo', true), '')::smallint;
begin
  if yo is null then return; end if;
  update afondo.avisos set pend = case when pend = 'descubrir' or (pend = 'toca' and p_tipo = 'comentario') then pend else p_tipo end
  where sala = p_sala and lado = 3 - yo;
end $$;
create or replace function afondo.al_jugar() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.dia is null and new.estado = 'abierta' then perform afondo.avisa(new.sala, 'toca'); end if;
    return null;
  end if;
  if old.a1 is null and new.a1 is not null then insert into afondo.dias values (new.sala, 1, afondo.hoy()) on conflict do nothing; end if;
  if old.a2 is null and new.a2 is not null then insert into afondo.dias values (new.sala, 2, afondo.hoy()) on conflict do nothing; end if;
  if old.estado = 'abierta' and new.estado = 'cerrada' then perform afondo.avisa(new.sala, 'descubrir'); end if;
  return null;
end $$;
create or replace trigger al_jugar after insert or update on afondo.preguntas for each row execute function afondo.al_jugar();
create or replace function afondo.al_comentar() returns trigger
language plpgsql set search_path = '' as $$
begin
  perform afondo.avisa((select sala from afondo.preguntas where id = new.pregunta), 'comentario');
  return null;
end $$;
create or replace trigger al_comentar after insert on afondo.notas for each row execute function afondo.al_comentar();

-- Primera vez: los días ya jugados salen de las preguntas cerradas.
insert into afondo.dias (sala, lado, dia)
select distinct p.sala, l.lado, (p.cerrada at time zone 'Europe/Madrid')::date
from afondo.preguntas p cross join (values (1::smallint), (2::smallint)) l(lado)
where p.estado = 'cerrada' and p.cerrada is not null and case l.lado when 1 then p.a1 else p.a2 end is not null
  and not exists (select 1 from afondo.dias)
on conflict do nothing;

create or replace function afondo.marca(p_sala text) returns text
language sql stable set search_path = '' as
$$ select version || '|' || afondo.hoy() from afondo.salas where id = p_sala $$;

-- Lo que ve cada persona. La respuesta ajena solo sale si la pregunta está cerrada.
create or replace function afondo.vista(p_sala text, yo smallint) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'v', afondo.marca(s.id),
    'yo', yo,
    'mi', case yo when 1 then s.n1 else s.n2 end,
    'su', case yo when 1 then s.n2 else s.n1 end,
    'unida', s.t2 is not null,
    'turno', s.turno,
    'milvl', case yo when 1 then s.l1 else s.l2 end,
    'mideseo', case yo when 1 then s.d1 else s.d2 end,
    'tope', least(s.l1, coalesce(s.l2, s.l1)),
    'deseo', s.d1 and s.d2,
    'hoy', afondo.hoy(),
    'usuario', (select u.usuario from afondo.usuarios u where u.sala = s.id and u.lado = yo),
    'superfil', exists (select 1 from afondo.usuarios u where u.sala = s.id and u.lado = 3 - yo),
    'cuenta', afondo.cuenta(s.id),
    'pausa', s.pausa,
    -- semanas en que los dos jugaron tres días o más; no dice quién faltó
    'semanas', (select count(*) from (select 1 from afondo.dias d where d.sala = s.id group by date_trunc('week', d.dia)
       having least(count(*) filter (where d.lado = 1), count(*) filter (where d.lado = 2)) >= 3) w),
    'semana', (select least(count(*) filter (where d.lado = 1), count(*) filter (where d.lado = 2), 3) from afondo.dias d
       where d.sala = s.id and date_trunc('week', d.dia) = date_trunc('week', afondo.hoy())),
    'memoria', jsonb_build_object(
      'hoy', exists (select 1 from afondo.memoria m where m.sala = s.id and m.lado = yo and m.dia = afondo.hoy()),
      'mia', (select jsonb_build_array(m.puntos, m.total) from afondo.memoria m where m.sala = s.id and m.lado = yo order by m.dia desc limit 1),
      'suya', (select jsonb_build_array(m.puntos, m.total) from afondo.memoria m where m.sala = s.id and m.lado <> yo order by m.dia desc limit 1)),
    'avisos', (select jsonb_build_object('hora', a.hora, 'n', (select count(*) from afondo.suscripciones c where c.sala = s.id and c.lado = yo))
       from afondo.avisos a where a.sala = s.id and a.lado = yo),
    'preguntas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'q', p.q, 'autor', p.autor, 'dia', p.dia, 'ronda', p.ronda, 'padre', p.padre, 'estado', p.estado,
        'xmia', case yo when 1 then p.x1 else p.x2 end, 'xsuya', case yo when 1 then p.x2 else p.x1 end,
        'creada', p.creada, 'cerrada', p.cerrada, 'acierto', p.acierto,
        'mia', case yo when 1 then p.a1 else p.a2 end,
        'contesto', case yo when 1 then p.a2 else p.a1 end is not null,
        'suya', case when p.estado = 'cerrada' then case yo when 1 then p.a2 else p.a1 end end,
        'frases', case when p.q->>'m' = 'verdades' and p.autor <> yo
                       then case p.autor when 1 then p.a1 else p.a2 end -> 't' end,
        'mireac', case yo when 1 then p.r1 else p.r2 end,
        'sureac', case yo when 1 then p.r2 else p.r1 end,
        'notas', case when p.estado = 'cerrada' then coalesce((
          select jsonb_agg(jsonb_build_object('id', n.id, 'yo', n.autor = yo, 'texto', n.texto) order by n.id)
          from afondo.notas n where n.pregunta = p.id), '[]'::jsonb) else '[]'::jsonb end
      ) order by p.id)
      from afondo.preguntas p where p.sala = s.id), '[]'::jsonb),
    'rondas', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'tipo', r.tipo, 'autor', r.autor, 'estado', r.estado, 'cerrada', r.cerrada) order by r.id)
      from afondo.rondas r where r.sala = s.id), '[]'::jsonb),
    'planes', coalesce((
      select jsonb_agg(jsonb_build_object('id', l.id, 'mio', l.autor = yo, 'titulo', l.titulo, 'cat', l.cat, 'fecha', l.fecha,
        'enlace', l.enlace, 'nota', l.nota, 'origen', l.origen, 'hecho', l.hecho,
        'yo', case yo when 1 then l.g1 else l.g2 end, 'otro', case yo when 1 then l.g2 else l.g1 end,
        'mirec', case yo when 1 then l.m1 else l.m2 end, 'surec', case yo when 1 then l.m2 else l.m1 end) order by l.id)
      from afondo.planes l where l.sala = s.id), '[]'::jsonb),
    -- los premios ajenos sin ganar solo se cuentan, no se leen
    'premios', coalesce((
      select jsonb_agg(jsonb_build_object('id', w.id, 'mio', w.autor = yo, 'texto', w.texto, 'grande', w.grande,
        'hito', w.hito, 'ganado', w.ganado, 'cobrado', w.cobrado) order by w.id)
      from afondo.premios w where w.sala = s.id and (w.autor = yo or w.ganado is not null)), '[]'::jsonb),
    'suspremios', (select jsonb_build_array(count(*) filter (where not w.grande), count(*) filter (where w.grande))
      from afondo.premios w where w.sala = s.id and w.autor <> yo and w.ganado is null),
    -- una cápsula no enseña su texto a nadie hasta su fecha
    'capsulas', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'mia', c.autor = yo, 'abre', c.abre, 'creada', c.creada,
        'texto', case when c.abre <= afondo.hoy() then c.texto end) order by c.abre, c.id)
      from afondo.capsulas c where c.sala = s.id), '[]'::jsonb))
  from afondo.salas s where s.id = p_sala
$$;

-- Comprueba y limpia una respuesta. En un Duelo exige también la apuesta (g).
create or replace function afondo.limpiar(q jsonb, tipo text, es_autor boolean, r jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare m text := q->>'m';
begin
  if tipo = 'duelo' and m = 'elige' and coalesce(r->>'p', '') in ('a','b') and coalesce(r->>'g', '') in ('a','b') then
    return jsonb_build_object('p', r->>'p', 'g', r->>'g');
  elsif tipo = 'duelo' and m = 'escala' and coalesce(r->>'s', '') ~ '^([1-9]|10)$' and coalesce(r->>'g', '') ~ '^([1-9]|10)$' then
    return jsonb_build_object('s', (r->>'s')::int, 'g', (r->>'g')::int);
  elsif tipo = 'duelo' then null;
  elsif tipo = 'relampago' then
    if coalesce(r->>'p', '') in ('a','b','x') then return jsonb_build_object('p', r->>'p'); end if;
  elsif m = 'elige' then
    if coalesce(r->>'p', '') in ('a','b') then return jsonb_build_object('p', r->>'p'); end if;
  elsif m = 'escala' then
    if coalesce(r->>'s', '') ~ '^([1-9]|10)$' then return jsonb_build_object('s', (r->>'s')::int); end if;
  elsif m = 'verdades' and es_autor then
    if coalesce(r->>'n', '') ~ '^[1-3]$' and btrim(coalesce(r->'t'->>0, '')) <> ''
      and btrim(coalesce(r->'t'->>1, '')) <> '' and btrim(coalesce(r->'t'->>2, '')) <> '' then
      return jsonb_build_object('n', (r->>'n')::int,
        't', jsonb_build_array(left(r->'t'->>0, 300), left(r->'t'->>1, 300), left(r->'t'->>2, 300)));
    end if;
  elsif m = 'verdades' then
    if coalesce(r->>'n', '') ~ '^[1-3]$' then return jsonb_build_object('n', (r->>'n')::int); end if;
  elsif btrim(coalesce(r->>'v', '')) <> '' then
    return jsonb_build_object('v', left(btrim(r->>'v'), 4000));
  end if;
  raise exception 'Falta la respuesta.';
end $$;

-- Comprueba una pregunta que llega de la web y la recorta.
create or replace function afondo.admitir(s afondo.salas, p_q jsonb) returns jsonb
language plpgsql stable set search_path = '' as $$
declare v_l int; v_m text := p_q->>'m';
begin
  if v_m is null or v_m not in ('abierta','elige','escala','adivina','frase','verdades','reto')
     or coalesce(p_q->>'q', '') = '' or coalesce(p_q->>'l', '') !~ '^[1-5]$' then
    raise exception 'Pregunta no válida.';
  end if;
  v_l := (p_q->>'l')::int;
  if v_l > least(s.l1, s.l2) then raise exception 'Ese nivel supera el que habéis acordado.'; end if;
  if p_q->>'t' = 'deseo' and not (s.d1 and s.d2) then raise exception 'Ese tema no está activado por los dos.'; end if;
  return jsonb_strip_nulls(jsonb_build_object('k', left(p_q->>'k', 40), 'm', v_m, 'l', v_l, 't', left(p_q->>'t', 20),
    'q', left(p_q->>'q', 300), 'h', left(p_q->>'h', 300), 'a', left(p_q->>'a', 120), 'b', left(p_q->>'b', 120), 'r', left(p_q->>'r', 20)));
end $$;

-- Una ronda se descubre entera cuando no queda nada por contestar.
create or replace function afondo.cerrar_ronda(p_ronda bigint) returns void
language plpgsql volatile set search_path = '' as $$
begin
  if exists (select 1 from afondo.preguntas where ronda = p_ronda and estado = 'abierta' and (a1 is null or a2 is null)) then return; end if;
  update afondo.preguntas set estado = 'cerrada', cerrada = now() where ronda = p_ronda and estado = 'abierta';
  update afondo.rondas set cerrada = now(), estado = case when exists (
    select 1 from afondo.preguntas where ronda = p_ronda and estado = 'cerrada') then 'cerrada' else 'pasada' end
  where id = p_ronda and estado = 'abierta';
end $$;

-- Solo para el panel de Supabase, si alguien pierde contraseña Y código:
--   select afondo.quitar_perfil('usuario');
-- Después, la otra persona puede generarle un enlace para volver a entrar.
create or replace function afondo.quitar_perfil(p_usuario text) returns text
language plpgsql volatile set search_path = '' as $$
declare u afondo.usuarios;
begin
  delete from afondo.usuarios where usuario = lower(btrim(p_usuario)) returning * into u;
  if u.usuario is null then return 'No existe ese usuario.'; end if;
  perform afondo.expulsar(u.sala, u.lado);
  return 'Perfil quitado. La sala y las respuestas siguen igual.';
end $$;

-- ---------- entrar en la sala ----------
create or replace function public.af_crear(p_clave text, p_nombre text, p_nivel int, p_deseo boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id text := substr(afondo.codigo(), 1, 16); v_t text := afondo.codigo(); v_i text := afondo.codigo();
begin
  if not exists (select 1 from afondo.config where clave = btrim(p_clave)) then
    perform pg_sleep(1);
    raise exception 'La clave de creación no es correcta.';
  end if;
  insert into afondo.salas (id, invitacion, n1, t1, l1, d1)
  values (v_id, afondo.huella(v_i), afondo.nombre(p_nombre), afondo.huella(v_t), afondo.nivel(p_nivel), coalesce(p_deseo, false));
  return jsonb_build_object('sala', v_id, 'token', v_t, 'invitacion', v_i, 'estado', afondo.vista(v_id, 1::smallint));
end $$;

create or replace function public.af_unirse(p_sala text, p_invitacion text, p_nombre text, p_nivel int, p_deseo boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_t text := afondo.codigo(); s afondo.salas;
begin
  select * into s from afondo.salas where id = p_sala for update;
  if s.id is null then raise exception 'Esta sala ya no existe.'; end if;
  if s.t2 is not null or s.invitacion is distinct from afondo.huella(p_invitacion) then
    raise exception 'Esta invitación ya se ha usado o no es válida.';
  end if;
  update afondo.salas set n2 = afondo.nombre(p_nombre), t2 = afondo.huella(v_t),
    l2 = afondo.nivel(p_nivel), d2 = coalesce(p_deseo, false), invitacion = null where id = p_sala;
  return jsonb_build_object('sala', p_sala, 'token', v_t, 'estado', afondo.vista(p_sala, 2::smallint));
end $$;

create or replace function public.af_invitar(p_sala text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_i text := afondo.codigo();
begin
  perform afondo.entrar(p_sala, p_token);
  update afondo.salas set invitacion = afondo.huella(v_i) where id = p_sala and t2 is null;
  if not found then raise exception 'Ya estáis los dos en la sala.'; end if;
  return jsonb_build_object('invitacion', v_i);
end $$;

-- Enlace para quien perdió el acceso. Solo mientras esa persona no tenga perfil.
create or replace function public.af_reinvitar(p_sala text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); v text := afondo.codigo();
begin
  if exists (select 1 from afondo.usuarios where sala = p_sala and lado = 3 - yo) then
    raise exception 'Ya tiene perfil: puede entrar con su usuario o con su código de recuperación.';
  end if;
  update afondo.salas set re_codigo = afondo.huella(v), re_lado = 3 - yo, re_fin = now() + interval '3 days'
  where id = p_sala and t2 is not null;
  if not found then raise exception 'Todavía no se ha unido nadie. Usa la invitación.'; end if;
  return jsonb_build_object('codigo', v);
end $$;

create or replace function public.af_reentrar(p_sala text, p_codigo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s afondo.salas; v text;
begin
  select * into s from afondo.salas where id = p_sala for update;
  if s.id is null then raise exception 'Esta sala ya no existe.'; end if;
  if s.re_codigo is null or s.re_codigo <> afondo.huella(p_codigo) or s.re_fin < now()
     or exists (select 1 from afondo.usuarios where sala = p_sala and lado = s.re_lado) then
    raise exception 'Este enlace ya se ha usado o ha caducado. Pide otro.';
  end if;
  update afondo.salas set re_codigo = null, re_fin = null where id = p_sala;
  perform afondo.expulsar(p_sala, s.re_lado);
  v := afondo.sesion(p_sala, s.re_lado);
  return jsonb_build_object('sala', p_sala, 'token', v, 'estado', afondo.vista(p_sala, s.re_lado));
end $$;

-- ---------- perfiles ----------
-- Los fallos se devuelven como {"error": ...}: una excepción desharía el contador de intentos.
create or replace function public.af_perfil(p_sala text, p_token text, p_usuario text, p_clave text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); u text := lower(btrim(coalesce(p_usuario, ''))); c text := afondo.cod_recuperacion();
begin
  if u !~ '^[a-z0-9._-]{3,24}$' then raise exception 'El usuario lleva de 3 a 24 letras sin tildes, números, punto o guion.'; end if;
  perform afondo.comprobar_clave(p_clave);
  if exists (select 1 from afondo.usuarios where sala = p_sala and lado = yo) then raise exception 'Ya tienes un perfil.'; end if;
  begin
    insert into afondo.usuarios (usuario, sala, lado, clave, recuperacion)
    values (u, p_sala, yo, extensions.crypt(p_clave, extensions.gen_salt('bf', 10)), afondo.huella(afondo.limpiar_cod(c)));
  exception when unique_violation then raise exception 'Ese usuario ya está cogido. Prueba con otro.'; end;
  update afondo.salas set re_codigo = null, re_fin = null where id = p_sala and re_lado = yo;
  return jsonb_build_object('codigo', c, 'estado', afondo.vista(p_sala, yo));
end $$;

create or replace function afondo.fallo(p_usuario text) returns void
language sql volatile set search_path = '' as $$
  update afondo.usuarios set fallos = case when fallos >= 4 then 0 else fallos + 1 end,
    bloqueado = case when fallos >= 4 then now() + interval '15 minutes' else bloqueado end where usuario = p_usuario
$$;

create or replace function public.af_entrar(p_usuario text, p_clave text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u afondo.usuarios;
begin
  select * into u from afondo.usuarios where usuario = lower(btrim(coalesce(p_usuario, ''))) for update;
  if u.usuario is null then
    perform extensions.crypt(left(coalesce(p_clave, ''), 72), extensions.gen_salt('bf', 10));
    return jsonb_build_object('error', 'Usuario o contraseña incorrectos.');
  end if;
  if u.bloqueado > now() then return jsonb_build_object('error', 'Demasiados intentos. Espera 15 minutos o usa tu código de recuperación.'); end if;
  if u.clave = extensions.crypt(coalesce(p_clave, ''), u.clave) then
    update afondo.usuarios set fallos = 0, bloqueado = null where usuario = u.usuario;
    return jsonb_build_object('sala', u.sala, 'token', afondo.sesion(u.sala, u.lado), 'estado', afondo.vista(u.sala, u.lado));
  end if;
  perform afondo.fallo(u.usuario);
  return jsonb_build_object('error', 'Usuario o contraseña incorrectos.');
end $$;

create or replace function public.af_recuperar(p_usuario text, p_codigo text, p_nueva text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u afondo.usuarios; c text := afondo.cod_recuperacion();
begin
  perform afondo.comprobar_clave(p_nueva);
  select * into u from afondo.usuarios where usuario = lower(btrim(coalesce(p_usuario, ''))) for update;
  if u.usuario is null or u.recuperacion <> afondo.huella(afondo.limpiar_cod(p_codigo)) then
    perform pg_sleep(1);
    return jsonb_build_object('error', 'El usuario o el código no son correctos.');
  end if;
  update afondo.usuarios set clave = extensions.crypt(p_nueva, extensions.gen_salt('bf', 10)),
    recuperacion = afondo.huella(afondo.limpiar_cod(c)), fallos = 0, bloqueado = null where usuario = u.usuario;
  perform afondo.expulsar(u.sala, u.lado);
  return jsonb_build_object('sala', u.sala, 'token', afondo.sesion(u.sala, u.lado), 'codigo', c, 'estado', afondo.vista(u.sala, u.lado));
end $$;

create or replace function public.af_cambiar_clave(p_sala text, p_token text, p_actual text, p_nueva text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); u afondo.usuarios;
begin
  perform afondo.comprobar_clave(p_nueva);
  select * into u from afondo.usuarios where sala = p_sala and lado = yo for update;
  if u.usuario is null then raise exception 'Todavía no tienes perfil.'; end if;
  if u.bloqueado > now() then return jsonb_build_object('error', 'Demasiados intentos. Espera 15 minutos.'); end if;
  if u.clave is distinct from extensions.crypt(coalesce(p_actual, ''), u.clave) then
    perform afondo.fallo(u.usuario);
    return jsonb_build_object('error', 'La contraseña actual no es correcta.');
  end if;
  update afondo.usuarios set clave = extensions.crypt(p_nueva, extensions.gen_salt('bf', 10)), fallos = 0 where usuario = u.usuario;
  perform afondo.expulsar(p_sala, yo);
  return jsonb_build_object('sala', p_sala, 'token', afondo.sesion(p_sala, yo), 'estado', afondo.vista(p_sala, yo));
end $$;

create or replace function public.af_enlace(p_sala text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  return jsonb_build_object('token', afondo.sesion(p_sala, afondo.entrar(p_sala, p_token)));
end $$;

create or replace function public.af_salir(p_sala text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare h text := afondo.huella(p_token);
begin
  delete from afondo.sesiones where id = h and sala = p_sala;
  update afondo.salas s set t1 = case when t1 = h then afondo.huella(afondo.codigo()) else t1 end,
    t2 = case when t2 = h then afondo.huella(afondo.codigo()) else t2 end
  where id = p_sala and (t1 = h or t2 = h)
    and exists (select 1 from afondo.usuarios u where u.sala = s.id and u.lado = case when s.t1 = h then 1 else 2 end);
  return '{"ok": true}'::jsonb;
end $$;

-- ---------- leer ----------
create or replace function public.af_estado(p_sala text, p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  return afondo.vista(p_sala, afondo.quien(p_sala, p_token));
end $$;

create or replace function public.af_novedades(p_sala text, p_token text, p_v text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare yo smallint := afondo.quien(p_sala, p_token);
begin
  if p_v = afondo.marca(p_sala) then return '{"igual": true}'::jsonb; end if;
  return afondo.vista(p_sala, yo);
end $$;

-- ---------- jugar ----------
create or replace function public.af_preguntar(p_sala text, p_token text, p_q jsonb, p_diaria boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); s afondo.salas; q jsonb;
begin
  select * into s from afondo.salas where id = p_sala;
  if s.t2 is null then raise exception 'Falta que se una la otra persona.'; end if;
  if (select count(*) from afondo.preguntas where sala = p_sala) >= 6000 then raise exception 'La sala está llena.'; end if;
  q := afondo.admitir(s, p_q);
  if p_diaria then
    insert into afondo.preguntas (sala, q, autor, dia)
    values (p_sala, q, yo, afondo.hoy()) on conflict (sala, dia) do nothing;
  else
    if s.turno <> yo then raise exception 'Le toca elegir a la otra persona.'; end if;
    if exists (select 1 from afondo.preguntas where sala = p_sala and dia is null and ronda is null and padre is null and estado = 'abierta') then
      raise exception 'Todavía hay una pregunta sin contestar.';
    end if;
    insert into afondo.preguntas (sala, q, autor) values (p_sala, q, yo);
    update afondo.salas set turno = 3 - yo where id = p_sala;
  end if;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_ronda(p_sala text, p_token text, p_tipo text, p_qs jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); s afondo.salas; n int; r bigint; x jsonb;
begin
  select * into s from afondo.salas where id = p_sala;
  if s.t2 is null then raise exception 'Falta que se una la otra persona.'; end if;
  if p_tipo is null or p_tipo not in ('mixta','relampago','duelo') or jsonb_typeof(p_qs) is distinct from 'array' then raise exception 'Ronda no válida.'; end if;
  -- si la otra persona acaba de empezar la misma ronda, se juega esa
  if exists (select 1 from afondo.rondas where sala = p_sala and tipo = p_tipo and estado = 'abierta') then return afondo.vista(p_sala, yo); end if;
  n := jsonb_array_length(p_qs);
  if n < 1 or n > 10 then raise exception 'Ronda no válida.'; end if;
  if (select count(*) from afondo.preguntas where sala = p_sala) >= 6000 then raise exception 'La sala está llena.'; end if;
  insert into afondo.rondas (sala, tipo, autor) values (p_sala, p_tipo, yo) returning id into r;
  for x in select value from jsonb_array_elements(p_qs) loop
    x := afondo.admitir(s, x);
    if (p_tipo = 'relampago' and x->>'m' <> 'elige') or (p_tipo = 'duelo' and x->>'m' not in ('elige','escala'))
       or (p_tipo = 'mixta' and x->>'m' not in ('abierta','frase','elige','escala')) then raise exception 'Ronda no válida.'; end if;
    insert into afondo.preguntas (sala, q, autor, ronda) values (p_sala, x, yo, r);
  end loop;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_responder(p_sala text, p_token text, p_id bigint, p_r jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); p afondo.preguntas; m text; r jsonb; v_tipo text;
begin
  select * into p from afondo.preguntas where id = p_id and sala = p_sala for update;
  if p.id is null then raise exception 'Esa pregunta ya no existe.'; end if;
  if p.estado <> 'abierta' then raise exception 'Esa pregunta ya está cerrada.'; end if;
  if (case yo when 1 then p.a1 else p.a2 end) is not null then raise exception 'Ya habías contestado.'; end if;
  select tipo into v_tipo from afondo.rondas where id = p.ronda;
  if v_tipo in ('relampago','duelo') then raise exception 'Esta ronda se contesta entera.'; end if;
  m := p.q->>'m';
  if m in ('reto','hilo') and p.autor = yo then raise exception 'Esta pregunta no es para ti.'; end if;
  if m = 'verdades' and p.autor <> yo and (case p.autor when 1 then p.a1 else p.a2 end) is null then
    raise exception 'Todavía no están escritas las tres frases.';
  end if;
  r := afondo.limpiar(p.q, v_tipo, p.autor = yo, p_r);
  if yo = 1 then update afondo.preguntas set a1 = r where id = p.id returning * into p;
  else update afondo.preguntas set a2 = r where id = p.id returning * into p; end if;
  if p.ronda is not null then perform afondo.cerrar_ronda(p.ronda);
  elsif m in ('reto','hilo') or (p.a1 is not null and p.a2 is not null) then
    update afondo.preguntas set estado = 'cerrada', cerrada = now() where id = p.id;
  end if;
  return afondo.vista(p_sala, yo);
end $$;

-- Relámpago y Duelo: todas las respuestas de una vez, {"id de pregunta": respuesta}
create or replace function public.af_ronda_responder(p_sala text, p_token text, p_ronda bigint, p_rs jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); o afondo.rondas; p afondo.preguntas; r jsonb;
begin
  select * into o from afondo.rondas where id = p_ronda and sala = p_sala;
  if o.id is null or o.estado <> 'abierta' or o.tipo not in ('relampago','duelo') then raise exception 'Esa ronda ya está cerrada.'; end if;
  for p in select * from afondo.preguntas where ronda = p_ronda and estado = 'abierta' order by id loop
    if (case yo when 1 then p.a1 else p.a2 end) is not null then raise exception 'Ya habías contestado esta ronda.'; end if;
    r := afondo.limpiar(p.q, o.tipo, p.autor = yo, p_rs->(p.id::text));
    if yo = 1 then update afondo.preguntas set a1 = r where id = p.id; else update afondo.preguntas set a2 = r where id = p.id; end if;
  end loop;
  perform afondo.cerrar_ronda(p_ronda);
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_ronda_dejar(p_sala text, p_token text, p_ronda bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  update afondo.rondas set estado = 'pasada', cerrada = now() where id = p_ronda and sala = p_sala and estado = 'abierta';
  if not found then raise exception 'Esa ronda ya está cerrada.'; end if;
  update afondo.preguntas set estado = 'pasada', cerrada = now(), a1 = null, a2 = null where ronda = p_ronda and estado = 'abierta';
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_pasar(p_sala text, p_token text, p_id bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); p afondo.preguntas;
begin
  update afondo.preguntas set estado = 'pasada', cerrada = now(), a1 = null, a2 = null
  where id = p_id and sala = p_sala and estado = 'abierta' returning * into p;
  if p.id is null then raise exception 'Esa pregunta ya está cerrada.'; end if;
  if p.ronda is not null then perform afondo.cerrar_ronda(p.ronda);
  elsif p.dia is null and p.padre is null then update afondo.salas set turno = p.autor where id = p_sala; end if;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_comentar(p_sala text, p_token text, p_id bigint, p_tipo text, p_valor text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); p afondo.preguntas;
begin
  select * into p from afondo.preguntas where id = p_id and sala = p_sala and estado = 'cerrada' for update;
  if p.id is null then raise exception 'Esa pregunta todavía no está cerrada.'; end if;
  if p_tipo = 'reaccion' then
    if yo = 1 then update afondo.preguntas set r1 = nullif(left(p_valor, 30), '') where id = p_id;
    else update afondo.preguntas set r2 = nullif(left(p_valor, 30), '') where id = p_id; end if;
  elsif p_tipo = 'acierto' and p.q->>'m' = 'adivina' and p.autor <> yo and p_valor in ('0','1','2') then
    update afondo.preguntas set acierto = p_valor::smallint where id = p_id;
  elsif p_tipo = 'memoria' and yo = 1 then update afondo.preguntas set x1 = not x1 where id = p_id;
  elsif p_tipo = 'memoria' then update afondo.preguntas set x2 = not x2 where id = p_id;
  elsif p_tipo = 'nota' and btrim(coalesce(p_valor, '')) <> '' then
    if (select count(*) from afondo.notas where pregunta = p_id) >= 300 then raise exception 'No caben más comentarios aquí.'; end if;
    insert into afondo.notas (pregunta, autor, texto) values (p_id, yo, left(btrim(p_valor), 2000));
  else raise exception 'No se ha podido guardar.';
  end if;
  return afondo.vista(p_sala, yo);
end $$;

-- Una repregunta por persona sobre cada respuesta. No gasta turno.
create or replace function public.af_hilo(p_sala text, p_token text, p_id bigint, p_texto text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); p afondo.preguntas; v text := left(btrim(coalesce(p_texto, '')), 300);
begin
  select * into p from afondo.preguntas where id = p_id and sala = p_sala and estado = 'cerrada';
  if p.id is null then raise exception 'Esa pregunta todavía no está cerrada.'; end if;
  if v = '' then raise exception 'Escribe la repregunta.'; end if;
  if (case yo when 1 then p.a2 else p.a1 end) is null then raise exception 'No hay respuesta sobre la que preguntar.'; end if;
  if (select count(*) from afondo.preguntas where sala = p_sala and padre is not null and autor = yo and estado = 'abierta') >= 10 then
    raise exception 'Ya hay diez repreguntas esperando. Deja que conteste alguna.'; end if;
  begin
    insert into afondo.preguntas (sala, q, autor, padre)
    values (p_sala, jsonb_build_object('k', 'h' || p.id || '-' || yo, 'm', 'hilo', 'l', p.q->'l', 't', p.q->'t', 'q', v), yo, p.id);
  exception when unique_violation then raise exception 'Ya has tirado del hilo en esta pregunta.'; end;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_memoria(p_sala text, p_token text, p_puntos int, p_total int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  if p_total is null or p_puntos is null or p_total < 1 or p_total > 10 or p_puntos < 0 or p_puntos > p_total then raise exception 'Resultado no válido.'; end if;
  insert into afondo.memoria values (p_sala, yo, afondo.hoy(), p_puntos, p_total) on conflict do nothing;
  insert into afondo.dias values (p_sala, yo, afondo.hoy()) on conflict do nothing;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_pausa(p_sala text, p_token text, p_pausa boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  update afondo.salas set pausa = coalesce(p_pausa, false) where id = p_sala;
  return afondo.vista(p_sala, yo);
end $$;

-- ---------- avisos en el móvil ----------
create or replace function public.af_avisos_clave() returns jsonb
language sql stable security definer set search_path = '' as $$ select jsonb_build_object('clave', vapid_pub) from afondo.config $$;

create or replace function public.af_suscribir(p_sala text, p_token text, p_endpoint text, p_p256dh text, p_auth text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  -- solo servidores de avisos conocidos, para que nadie use esto contra otra web
  if coalesce(p_endpoint, '') !~ '^https://([a-z0-9.-]+\.)?(googleapis\.com|push\.apple\.com|push\.services\.mozilla\.com|notify\.windows\.com)/' or length(p_endpoint) > 1000
     or coalesce(p_p256dh, '') !~ '^[A-Za-z0-9_-]{80,100}$' or coalesce(p_auth, '') !~ '^[A-Za-z0-9_-]{16,40}$' then
    raise exception 'Este navegador no permite recibir los avisos.';
  end if;
  insert into afondo.suscripciones (sala, lado, endpoint, p256dh, auth) values (p_sala, yo, p_endpoint, p_p256dh, p_auth)
  on conflict (endpoint) do update set sala = excluded.sala, lado = excluded.lado, p256dh = excluded.p256dh, auth = excluded.auth;
  delete from afondo.suscripciones where id in (select id from afondo.suscripciones where sala = p_sala and lado = yo order by id desc offset 10);
  insert into afondo.avisos (sala, lado, hora) values (p_sala, yo, 20) on conflict do nothing;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_desuscribir(p_sala text, p_token text, p_endpoint text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  delete from afondo.suscripciones where endpoint = p_endpoint and sala = p_sala and lado = yo;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_avisos_hora(p_sala text, p_token text, p_hora int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  if p_hora is not null and (p_hora < 8 or p_hora > 22) then raise exception 'Elige una hora entre las 8 y las 22.'; end if;
  update afondo.avisos set hora = p_hora where sala = p_sala and lado = yo;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_avisos_probar(p_sala text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  update afondo.avisos set pend = 'prueba' where sala = p_sala and lado = yo;
  return '{"ok": true}'::jsonb;
end $$;

-- La web lo llama al ver novedades: ya no hace falta avisar.
create or replace function public.af_visto(p_sala text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.quien(p_sala, p_token);
begin
  update afondo.avisos set pend = null where sala = p_sala and lado = yo and pend is not null and pend <> 'prueba';
  return '{"ok": true}'::jsonb;
end $$;

-- Solo para el servicio de avisos (clave secreta del proyecto).
create or replace function public.srv_af_vapid(p_pub text, p_priv text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if p_pub is not null and p_priv is not null then
    update afondo.config set vapid_pub = p_pub, vapid_priv = p_priv where vapid_pub is null;
  end if;
  return (select jsonb_build_object('pub', vapid_pub, 'priv', vapid_priv) from afondo.config);
end $$;

create or replace function public.srv_af_sacar(p_llave text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a record; t text; h int := extract(hour from now() at time zone 'Europe/Madrid'); o jsonb := '[]'::jsonb;
begin
  if not exists (select 1 from afondo.config where llave = p_llave) then return null; end if;
  for a in select v.*, s.pausa from afondo.avisos v join afondo.salas s on s.id = v.sala
           where exists (select 1 from afondo.suscripciones c where c.sala = v.sala and c.lado = v.lado) for update of v skip locked loop
    t := null;
    if a.pend = 'prueba' then t := 'prueba';
    elsif a.pend is not null and h between 8 and 22 and (a.ultimo is null or a.ultimo < now() - interval '10 minutes') then t := a.pend;
    elsif a.hora = h and a.recordado is distinct from afondo.hoy() and not a.pausa
      and not exists (select 1 from afondo.dias d where d.sala = a.sala and d.lado = a.lado and d.dia = afondo.hoy()) then t := 'recordar';
    end if;
    if t is null then continue; end if;
    update afondo.avisos set pend = null, ultimo = case when t = 'prueba' then ultimo else now() end,
      recordado = case when t = 'recordar' then afondo.hoy() else recordado end where sala = a.sala and lado = a.lado;
    o := o || (select jsonb_agg(jsonb_build_object('id', c.id, 'endpoint', c.endpoint, 'p256dh', c.p256dh, 'auth', c.auth, 'tipo', t))
               from afondo.suscripciones c where c.sala = a.sala and c.lado = a.lado);
  end loop;
  return o;
end $$;

-- ¿Hay algo que enviar? Lo mira el programador cada minuto y solo entonces despierta al servicio.
create or replace function afondo.hay_avisos() returns boolean
language sql stable set search_path = '' as $$
  select (select vapid_pub is null from afondo.config) or exists (
    select 1 from afondo.avisos a join afondo.salas s on s.id = a.sala, extract(hour from now() at time zone 'Europe/Madrid') h
    where exists (select 1 from afondo.suscripciones c where c.sala = a.sala and c.lado = a.lado)
      and (a.pend = 'prueba' or (a.pend is not null and h between 8 and 22 and (a.ultimo is null or a.ultimo < now() - interval '10 minutes'))
        or (a.hora = h and a.recordado is distinct from afondo.hoy() and not s.pausa
            and not exists (select 1 from afondo.dias d where d.sala = a.sala and d.lado = a.lado and d.dia = afondo.hoy()))))
$$;

create or replace function public.srv_af_baja(p_id bigint) returns void
language sql security definer set search_path = '' as $$ delete from afondo.suscripciones where id = p_id $$;

-- ---------- planes ----------
create or replace function public.af_plan(p_sala text, p_token text, p_accion text, p_id bigint, p_d jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); v_t text := left(btrim(coalesce(p_d->>'titulo', '')), 160);
  v_e text := nullif(left(btrim(coalesce(p_d->>'enlace', '')), 500), ''); v_f date; v_c text := left(coalesce(p_d->>'cat', 'otro'), 20);
  v_n text := nullif(left(btrim(coalesce(p_d->>'nota', '')), 1000), '');
begin
  if p_accion in ('crear','editar') then
    if v_t = '' then raise exception 'Escribe el plan.'; end if;
    if v_e is not null and v_e !~* '^https?://' then raise exception 'El enlace no es válido.'; end if;
    if coalesce(p_d->>'fecha', '') <> '' then
      if p_d->>'fecha' !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'La fecha no es válida.'; end if;
      v_f := (p_d->>'fecha')::date;
    end if;
  end if;
  if p_accion = 'crear' then
    if (select count(*) from afondo.planes where sala = p_sala) >= 1000 then raise exception 'La lista está llena.'; end if;
    insert into afondo.planes (sala, autor, titulo, cat, fecha, enlace, nota, g1, g2, origen)
    values (p_sala, yo, v_t, v_c, v_f, v_e, v_n, yo = 1, yo = 2, nullif(left(p_d->>'origen', 40), ''))
    on conflict (sala, origen) do nothing;
  elsif p_accion = 'borrar' then delete from afondo.planes where id = p_id and sala = p_sala;
  else
    if p_accion = 'editar' then update afondo.planes set titulo = v_t, cat = v_c, fecha = v_f, enlace = v_e, nota = v_n where id = p_id and sala = p_sala;
    elsif p_accion = 'gusta' and yo = 1 then update afondo.planes set g1 = not g1 where id = p_id and sala = p_sala;
    elsif p_accion = 'gusta' then update afondo.planes set g2 = not g2 where id = p_id and sala = p_sala;
    elsif p_accion = 'hecho' then update afondo.planes set hecho = now() where id = p_id and sala = p_sala and hecho is null;
    elsif p_accion = 'reabrir' then update afondo.planes set hecho = null where id = p_id and sala = p_sala;
    elsif p_accion = 'recuerdo' and yo = 1 then update afondo.planes set m1 = v_n where id = p_id and sala = p_sala;
    elsif p_accion = 'recuerdo' then update afondo.planes set m2 = v_n where id = p_id and sala = p_sala;
    else raise exception 'No se ha podido guardar.'; end if;
    if not found then raise exception 'Ese plan ya no está en la lista.'; end if;
  end if;
  return afondo.vista(p_sala, yo);
end $$;

-- ---------- premios, hitos y cápsulas ----------
create or replace function public.af_premio(p_sala text, p_token text, p_accion text, p_id bigint, p_texto text, p_grande boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  if p_accion = 'crear' then
    if btrim(coalesce(p_texto, '')) = '' then raise exception 'Escribe el premio.'; end if;
    if (select count(*) from afondo.premios where sala = p_sala and autor = yo) >= 100 then raise exception 'No caben más premios.'; end if;
    insert into afondo.premios (sala, autor, texto, grande) values (p_sala, yo, left(btrim(p_texto), 200), coalesce(p_grande, false));
  elsif p_accion = 'borrar' then delete from afondo.premios where id = p_id and sala = p_sala and autor = yo and ganado is null;
  elsif p_accion = 'cobrar' then update afondo.premios set cobrado = case when cobrado is null then now() end where id = p_id and sala = p_sala and ganado is not null;
  else raise exception 'No se ha podido guardar.'; end if;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_hito(p_sala text, p_token text, p_hito int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token); g boolean := p_hito in (100, 200, 300, 400, 500); w bigint;
begin
  if p_hito is null or p_hito not in (25, 100, 150, 200, 250, 300, 350, 400, 450, 500) then raise exception 'Ese hito no tiene premio.'; end if;
  if afondo.cuenta(p_sala) < p_hito then raise exception 'Todavía no habéis llegado a ese hito.'; end if;
  if exists (select 1 from afondo.premios where sala = p_sala and hito = p_hito) then return afondo.vista(p_sala, yo); end if;
  select id into w from afondo.premios where sala = p_sala and ganado is null and grande = g order by random() limit 1;
  if w is null then raise exception 'No hay premios % guardados. Escribid alguno antes de abrirlo.', case when g then 'grandes' else 'normales' end; end if;
  update afondo.premios set hito = p_hito, ganado = now() where id = w;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_capsula(p_sala text, p_token text, p_accion text, p_id bigint, p_texto text, p_abre date) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  if p_accion = 'crear' then
    if afondo.cuenta(p_sala) < 75 then raise exception 'La cápsula se desbloquea con 75 preguntas.'; end if;
    if btrim(coalesce(p_texto, '')) = '' then raise exception 'Escribe la carta.'; end if;
    if p_abre is null or p_abre <= afondo.hoy() or p_abre > afondo.hoy() + 3660 then raise exception 'Elige una fecha futura, a menos de diez años.'; end if;
    if (select count(*) from afondo.capsulas where sala = p_sala and autor = yo) >= 50 then raise exception 'No caben más cápsulas.'; end if;
    insert into afondo.capsulas (sala, autor, texto, abre) values (p_sala, yo, left(btrim(p_texto), 8000), p_abre);
  elsif p_accion = 'borrar' then delete from afondo.capsulas where id = p_id and sala = p_sala and autor = yo;
  else raise exception 'No se ha podido guardar.'; end if;
  return afondo.vista(p_sala, yo);
end $$;

-- ---------- ajustes ----------
create or replace function public.af_ajustes(p_sala text, p_token text, p_nombre text, p_nivel int, p_deseo boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare yo smallint := afondo.entrar(p_sala, p_token);
begin
  if yo = 1 then update afondo.salas set n1 = afondo.nombre(p_nombre), l1 = afondo.nivel(p_nivel), d1 = coalesce(p_deseo, false) where id = p_sala;
  else update afondo.salas set n2 = afondo.nombre(p_nombre), l2 = afondo.nivel(p_nivel), d2 = coalesce(p_deseo, false) where id = p_sala; end if;
  return afondo.vista(p_sala, yo);
end $$;

create or replace function public.af_borrar(p_sala text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform afondo.entrar(p_sala, p_token);
  delete from afondo.salas where id = p_sala;
  -- también de las copias previas a cada versión, si existen
  if to_regclass('afondo_copia.salas') is not null then
    execute 'delete from afondo_copia.notas where pregunta in (select id from afondo_copia.preguntas where sala = $1)' using p_sala;
    execute 'delete from afondo_copia.preguntas where sala = $1' using p_sala;
    execute 'delete from afondo_copia.salas where id = $1' using p_sala;
  end if;
  if to_regclass('afondo_copia.salas_v3') is not null then
    execute 'delete from afondo_copia.notas_v3 where pregunta in (select id from afondo_copia.preguntas_v3 where sala = $1)' using p_sala;
    execute 'delete from afondo_copia.preguntas_v3 where sala = $1' using p_sala;
    execute 'delete from afondo_copia.planes_v3 where sala = $1' using p_sala;
    execute 'delete from afondo_copia.salas_v3 where id = $1' using p_sala;
  end if;
  return '{"borrada": true}'::jsonb;
end $$;

-- ---------- permisos ----------
revoke all on all functions in schema afondo from public, anon, authenticated;
grant usage on schema public to anon;
do $$ declare f regprocedure; begin
  for f in select p.oid::regprocedure from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'af\_%' loop
    execute format('revoke all on function %s from public', f);
    execute format('grant execute on function %s to anon', f);
  end loop;
end $$;

revoke all on function public.srv_af_vapid(text,text), public.srv_af_sacar(text), public.srv_af_baja(bigint) from public, anon, authenticated;
grant execute on function public.srv_af_vapid(text,text), public.srv_af_sacar(text), public.srv_af_baja(bigint) to service_role;

commit;

notify pgrst, 'reload schema';

select clave as "TU CLAVE DE CREACIÓN (guárdala)" from afondo.config;
