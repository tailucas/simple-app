#!/usr/bin/env python
import asyncio
import configparser
import locale
import logging
import os
import threading
import time

from tailucas_pylib import APP_NAME, WORK_DIR, app_config, log, threads
from tailucas_pylib.health import HealthServer, HealthState
from tailucas_pylib.process import SignalHandler
from tailucas_pylib.threads import bye, die, thread_nanny
from tailucas_pylib.zmq import zmq_term


async def main():
    log.setLevel(logging.DEBUG)
    # ensure proper signal handling; must be main thread
    signal_handler = SignalHandler()
    nanny = threading.Thread(
        name="nanny", target=thread_nanny, args=(signal_handler,), daemon=True
    )
    # test inherited locale settings
    if "LC_ALL" in os.environ:
        locale.setlocale(locale.LC_ALL, os.environ["LC_ALL"])
        conv = locale.localeconv()
        int_curr_symbol = str(conv["int_curr_symbol"]).rstrip()
        currency_symbol = str(conv["currency_symbol"])
        if int_curr_symbol is None or len(int_curr_symbol) == 0:
            raise AssertionError(
                "Locale settings are incomplete. Local currency configuration is not available."
            )
        log.info(
            f"Locale is {locale.getlocale()} using currency symbols [{int_curr_symbol}] => [{currency_symbol}]"
        )
    else:
        log.warning("No locale settings found for currency and date configurations.")
    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)
    # startup completed
    # back to INFO logging
    log.setLevel(logging.INFO)
    try:
        # start thread nanny
        nanny.start()
        config_value = None
        try:
            config_value = app_config.getint("app", "simple_config")
        except configparser.NoSectionError:
            log.warning(
                "No configuration found, likely due to being run outside of the container context."
            )
        env_vars = list(os.environ)
        env_vars.sort()

        log.info(
            f"Startup complete with {config_value=!s} and {len(env_vars)} environment variables visible: {env_vars}. {WORK_DIR=}."
        )
        health_state = HealthState(
            started_at=time.monotonic(),
            details={"app_name": APP_NAME},
        )
        health_server = HealthServer(state=health_state, host="127.0.0.1", port=8088)
        health_server.start()
        health_state.mark_ready()

        threads.interruptable_sleep.wait()
        log.info("Shutting down...")
    finally:
        if "health_state" in locals():
            health_state.mark_not_ready()
        if "health_server" in locals():
            health_server.stop()
        die()
        zmq_term()
        loop.close()
    bye()


if __name__ == "__main__":
    asyncio.run(main())
