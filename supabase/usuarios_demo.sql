-- Alta de usuarios en INSA (correr DESPUÉS de crear cada usuario en Supabase > Authentication > Users > Add user).
-- Reemplazar los emails. Solo quien está en insa.perfiles y activo ve datos de INSA; el resto de los usuarios
-- del proyecto (por ejemplo, los del otro sistema) no ve nada.
--
-- Roles disponibles: direccion, administracion, gerente_proyectos, supervisor, coordinacion, tecnica, taller.
-- En la demo todos los roles ven y cargan todo; los permisos por rol llegan antes de producción.

insert into insa.perfiles (id, nombre, roles)
select id, 'Alberto', '{administracion,gerente_proyectos,supervisor}' from auth.users where email = 'EMAIL_DE_ALBERTO'
on conflict (id) do update set roles = excluded.roles, activo = true;

-- Coordinación: carga a diario partes, gastos y remitos. Hace falta un segundo usuario para mostrar
-- la regla "quien carga no aprueba" (Alberto aprueba lo que carga Coordinación).
insert into insa.perfiles (id, nombre, roles)
select id, 'Coordinación (demo)', '{coordinacion}' from auth.users where email = 'EMAIL_DE_COORDINACION'
on conflict (id) do update set roles = excluded.roles, activo = true;

-- Para dar de baja sin perder historial:  update insa.perfiles set activo = false where nombre = '...';
