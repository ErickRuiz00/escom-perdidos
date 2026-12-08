-- Aplicar MANUALMENTE después de 202611300001. Búsqueda y paginación del
-- catálogo en el servidor: la app pide páginas de 20 en lugar de todo el catálogo.
begin;

create extension if not exists pg_trgm with schema extensions;

-- Texto normalizado para buscar: minúsculas, sin acentos e incluyendo la
-- etiqueta en español de la categoría (la app normaliza la consulta igual).
alter table public.found_items add column search_text text generated always as (
  translate(lower(
    title || ' ' || description || ' ' || zone || ' ' ||
    case category
      when 'electronics' then 'Electrónica'
      when 'documents' then 'Credenciales y documentos'
      when 'keys' then 'Llaves'
      when 'clothing' then 'Ropa y accesorios'
      when 'supplies' then 'Útiles y libros'
      when 'bottles' then 'Termos y botellas'
      when 'bags' then 'Mochilas y estuches'
      else 'Otros'
    end
  ), 'áéíóúü', 'aeiouu')
) stored;

-- ilike '%palabra%' usa este índice de trigramas.
create index found_items_search on public.found_items
  using gin (search_text extensions.gin_trgm_ops) where status = 'active';
-- Un índice por orden del catálogo; el de más recientes ya existe (found_items_catalog).
create index found_items_catalog_oldest on public.found_items (created_at, id) where status = 'active';
create index found_items_catalog_found_on on public.found_items (found_on desc, id) where status = 'active';
create index found_items_catalog_title on public.found_items (title, id) where status = 'active';

commit;
