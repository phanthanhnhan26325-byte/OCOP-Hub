import { NextRequest, NextResponse } from 'next/server';
import { env } from '@/lib/env';
import { supabaseServer } from '@/lib/supabase/server';

export async function GET(request: NextRequest) {
  const code = request.nextUrl.searchParams.get('code');
  if (!code) {
    return NextResponse.redirect(new URL('/reset-password?error=invalid-link', env.APP_URL));
  }

  const supabase = await supabaseServer();
  const { error } = await supabase.auth.exchangeCodeForSession(code);
  if (error) {
    return NextResponse.redirect(new URL('/reset-password?error=invalid-link', env.APP_URL));
  }

  return NextResponse.redirect(new URL('/reset-password', env.APP_URL));
}
