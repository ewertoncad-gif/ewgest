// Consulta exclusivamente leitura ao OMIE de demonstração. Não usa service_role.
import { createClient } from 'npm:@supabase/supabase-js@2.119.0';
import { createHandler, authorizeTrialCaller } from './consulta.mjs';

const url = Deno.env.get('SUPABASE_URL');
const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
if (!url || !anonKey) throw new Error('Supabase environment not configured');
Deno.serve(createHandler({
  getEnv: (name: string) => Deno.env.get(name),
  authorize: (header: string, empresa: string) => {
    const scoped = createClient(url, anonKey, {auth: {persistSession: false, autoRefreshToken: false}, global: {headers: {Authorization: header}}});
    return authorizeTrialCaller(scoped, header, empresa);
  },
}));
