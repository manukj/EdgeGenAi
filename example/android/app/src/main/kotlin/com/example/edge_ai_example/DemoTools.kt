package com.example.edge_ai_example

import androidx.annotation.RequiresApi
import androidx.appfunctions.AppFunctionAccessLevel
import androidx.appfunctions.AppFunctionDeclaration
import androidx.appfunctions.AppFunctionService
import androidx.appfunctions.AppFunctionServiceEntryPoint
import androidx.appfunctions.ExperimentalAppFunctionsApi
import androidx.appfunctions.metadata.AppFunctionMetadata
import java.time.LocalDate

@RequiresApi(36)
@AppFunctionServiceEntryPoint(
    serviceName = "DemoAppFunctionService",
    appFunctionXmlFileName = "demo_app_functions",
)
abstract class DemoTools : AppFunctionService() {
    /**
     * Returns simulated weather for a city.
     * @param city City name.
     */
    @OptIn(ExperimentalAppFunctionsApi::class)
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    @AppFunctionAccessLevel(
        level = AppFunctionMetadata.ACCESS_LEVEL_SELF,
        isCompatEnforcementEnabled = true,
    )
    suspend fun getWeather(city: String): String = WeatherBridge.lookup(city)

    /** Returns today's local calendar date in ISO format. */
    @OptIn(ExperimentalAppFunctionsApi::class)
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    @AppFunctionAccessLevel(
        level = AppFunctionMetadata.ACCESS_LEVEL_SELF,
        isCompatEnforcementEnabled = true,
    )
    suspend fun getLocalDate(): String = LocalDate.now().toString()
}
