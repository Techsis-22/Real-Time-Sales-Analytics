"""The connection shared by the scripts."""
import pyodbc


def connect():
    return pyodbc.connect(r"DRIVER={ODBC Driver 17 for SQL Server};SERVER=localhost\SQLEXPRESS;DATABASE=Realtime_Sales;Trusted_Connection=yes;")
