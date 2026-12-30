-- A fondo: programador de avisos. Ejecutar una vez, después de supabase.sql y de publicar la función «avisos».
create extension if not exists pg_cron;
create extension if not exists pg_net;

create or replace function afondo.tic() returns void
language plpgsql set search_path = '' as $$
begin
  if afondo.hay_avisos() then
    perform net.http_post(url := 'https://wddlsieodtuclbojiipr.supabase.co/functions/v1/avisos', body := '{}'::jsonb,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-llave', (select llave from afondo.config)), timeout_milliseconds := 20000);
  end if;
end $$;
revoke all on function afondo.tic() from public, anon, authenticated;

select cron.schedule('a-fondo-avisos', '* * * * *', 'select afondo.tic()');
select cron.schedule('a-fondo-limpieza', '17 4 * * *', $$delete from cron.job_run_details where end_time < now() - interval '2 days'$$);
